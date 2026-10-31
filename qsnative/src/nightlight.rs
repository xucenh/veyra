//! Native blue-light filter for Hyprland and niri.
//!
//! Two compositor protocols do the same job:
//! - Hyprland exposes the privileged `hyprland_ctm_control_manager_v1`, which
//!   sets a 3x3 color-transform matrix per `wl_output` (same mechanism
//!   `hyprsunset` uses).
//! - wlroots/smithay compositors (niri) expose
//!   `zwlr_gamma_control_manager_v1`: a per-output 16-bit gamma LUT handed to
//!   the compositor as a file descriptor. niri does NOT implement CTM.
//!
//! The daemon binds whichever manager the compositor advertises (CTM is tried
//! first, so Hyprland keeps its native path; niri falls back to the LUT) and
//! applies the same white-point scaling through it, so the QML side is
//! identical.
//!
//! Changes fade instead of jumping: the state is stored as per-channel
//! multipliers and the daemon interpolates toward the new target with an
//! exponential ease (see `fade_step`), repainting the outputs every ~20 ms
//! while moving. Interpolating multipliers (not Kelvin) keeps toggle-off a
//! smooth fade to neutral rather than a flash through 0K.
//!
//! The filter stays applied only while the binding client is alive, so this
//! runs as a persistent daemon. It listens on a Unix socket for state changes
//! from the QML side and reapplies the transform to every output. A
//! single-instance guard keeps reloads of the shell from stacking daemons
//! (which would reset the filter when one of them exits).

use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::raw::{c_char, c_int, c_short, c_ulong};
use std::os::unix::io::{AsFd, FromRawFd, OwnedFd};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;

use wayland_client::globals::{registry_queue_init, GlobalList, GlobalListContents};
use wayland_client::protocol::{wl_output, wl_registry};
use wayland_client::{Connection, Dispatch, QueueHandle};

pub mod hyprland_ctm {
    use wayland_client;
    use wayland_client::protocol::*;

    pub mod __interfaces {
        use wayland_client::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/hyprland-ctm-control-v1.xml");
    }

    use self::__interfaces::*;

    wayland_scanner::generate_client_code!("protocols/hyprland-ctm-control-v1.xml");
}

pub mod wlr_gamma {
    use wayland_client;
    use wayland_client::protocol::*;

    pub mod __interfaces {
        use wayland_client::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/wlr-gamma-control-unstable-v1.xml");
    }

    use self::__interfaces::*;

    wayland_scanner::generate_client_code!("protocols/wlr-gamma-control-unstable-v1.xml");
}

use hyprland_ctm::hyprland_ctm_control_manager_v1::{
    Event as CtmEvent, HyprlandCtmControlManagerV1,
};
use wlr_gamma::zwlr_gamma_control_manager_v1::{Event as GammaMgrEvent, ZwlrGammaControlManagerV1};
use wlr_gamma::zwlr_gamma_control_v1::{Event as GammaEvent, ZwlrGammaControlV1};

extern "C" {
    fn memfd_create(name: *const c_char, flags: u32) -> c_int;
}

// ── Colour math ─────────────────────────────────────────────────────────────

/// Tanner Helland's approximation of a black-body white point, returned as the
/// per-channel multipliers (0..1) applied to red, green and blue. 6500K is the
/// neutral daylight reference (all 1.0).
pub fn matrix_for_kelvin(temp: u32) -> [f64; 3] {
    let t = temp as f64 / 100.0;

    let r;
    let g;
    let b;

    if t <= 66.0 {
        r = 255.0;
        g = (99.4708025861 * t.ln() - 161.1195681661).clamp(0.0, 255.0);
        if t <= 19.0 {
            b = 0.0;
        } else {
            b = ((t - 10.0).ln() * 138.5177312231 - 305.0447927307).clamp(0.0, 255.0);
        }
    } else {
        r = (329.698727446 * (t - 60.0).powf(-0.1332047592)).clamp(0.0, 255.0);
        g = (288.1221695283 * (t - 60.0).powf(-0.0755148492)).clamp(0.0, 255.0);
        b = 255.0;
    }

    [r / 255.0, g / 255.0, b / 255.0]
}

/// Translate the requested state into per-channel multipliers (0..1) for red,
/// green and blue. `kelvin == 0` means "off" (identity). `gamma` is a uniform
/// multiplier in 0..1 applied after the white-point shift. Multipliers (not
/// Kelvin) are what the fade interpolates: going through 0K would flash.
pub fn target_for(kelvin: u32, gamma: f64) -> [f64; 3] {
    if kelvin == 0 {
        return [1.0, 1.0, 1.0];
    }
    let w = matrix_for_kelvin(kelvin);
    [w[0] * gamma, w[1] * gamma, w[2] * gamma]
}

/// Time constant of the fade, in seconds. With a 70 ms repaint budget the fade
/// costs ~5 commits over ~350 ms — enough to read as a fade, cheap enough to
/// not stall the compositor.
const FADE_TAU: f64 = 0.045;
/// Per-channel distance at which the fade snaps and stops repainting.
const FADE_SNAP: f64 = 1.0 / 2048.0;
/// Minimum gap between two `set_gamma`/CTM commits. A gamma commit makes the
/// compositor do a full atomic commit (~10 ms on this AMD laptop): pushing
/// them at 60 Hz saturated niri's event loop and the whole desktop (mouse
/// included) stalled for hundreds of ms. 14 Hz keeps each hitch at one frame
/// while still reading as a fade.
const MIN_FRAME: f64 = 0.07;
/// A change this small is a slider step, not a mode switch: apply it at once.
/// Easing every drag step made the screen trail the slider (felt as lag).
const SNAP_DELTA: f64 = 0.12;

/// Apply small changes instantly. Returns true when something changed.
pub fn snap_small(current: &mut [f64; 3], target: [f64; 3]) -> bool {
    let big = current
        .iter()
        .zip(target)
        .any(|(c, t)| (t - c).abs() >= SNAP_DELTA);
    if big {
        return false;
    }
    let changed = *current != target;
    *current = target;
    changed
}

/// Advance `current` toward `target` by `dt` seconds. Returns true while the
/// values changed (the caller must then repaint the outputs). Frame-rate
/// independent, so a slow daemon tick fades in one big step instead of
/// stretching the duration.
pub fn fade_step(current: &mut [f64; 3], target: [f64; 3], dt: f64) -> bool {
    let alpha = 1.0 - (-dt.clamp(0.0, 0.1) / FADE_TAU).exp();
    let mut changed = false;
    for (channel, wanted) in current.iter_mut().zip(target) {
        let delta = wanted - *channel;
        if delta.abs() < FADE_SNAP {
            if *channel != wanted {
                *channel = wanted;
                changed = true;
            }
        } else {
            *channel += delta * alpha;
            changed = true;
        }
    }
    changed
}

/// Per-channel gamma ramps for the wlr protocol: a linear identity ramp scaled
/// by the current multipliers. Identity multipliers yield the compositor's
/// default ramp.
pub fn gamma_ramps(size: u32, white: [f64; 3]) -> [Vec<u16>; 3] {
    let n = size.max(2) as usize;
    let mut ramps = [
        Vec::with_capacity(n),
        Vec::with_capacity(n),
        Vec::with_capacity(n),
    ];
    for i in 0..n {
        let step = i as f64 / (n - 1) as f64;
        for (channel, ramp) in ramps.iter_mut().enumerate() {
            ramp.push(
                (step * white[channel] * 65535.0)
                    .round()
                    .clamp(0.0, 65535.0) as u16,
            );
        }
    }
    ramps
}

/// Pack the three ramps into the byte layout the wlr protocol expects: red,
/// green, blue, each `size` little/native-endian u16 entries.
fn gamma_table_bytes(ramps: &[Vec<u16>; 3]) -> Vec<u8> {
    let mut out = Vec::with_capacity((ramps[0].len() + ramps[1].len() + ramps[2].len()) * 2);
    for ramp in ramps {
        for value in ramp {
            out.extend_from_slice(&value.to_ne_bytes());
        }
    }
    out
}

/// Write the gamma table into a memfd and hand the compositor the fd. The fd
/// is dup'ed by the Wayland backend when the request is queued, so it can be
/// dropped right after `set_gamma`.
fn gamma_fd(ramps: &[Vec<u16>; 3]) -> Option<OwnedFd> {
    let bytes = gamma_table_bytes(ramps);
    let name = b"qsnative-gamma\0";
    let raw = unsafe { memfd_create(name.as_ptr().cast(), 0) };
    if raw < 0 {
        eprintln!(
            "qsnative nightlight: memfd_create failed: {}",
            std::io::Error::last_os_error()
        );
        return None;
    }
    let mut file = std::fs::File::from(unsafe { OwnedFd::from_raw_fd(raw) });
    if let Err(e) = file.write_all(&bytes) {
        eprintln!("qsnative nightlight: write gamma table: {e}");
        return None;
    }
    if let Err(e) = file.seek(SeekFrom::Start(0)) {
        eprintln!("qsnative nightlight: rewind gamma table: {e}");
        return None;
    }
    Some(file.into())
}

// ── Socket path / state ─────────────────────────────────────────────────────

fn socket_path() -> PathBuf {
    if let Ok(p) = std::env::var("QSNATIVE_NIGHTLIGHT_SOCK") {
        return PathBuf::from(p);
    }
    // Per-shell instance dir: another quickshell process gets its own dir.
    crate::instance_dir().join("qsnative-nightlight.sock")
}

// ── Daemon ──────────────────────────────────────────────────────────────────

/// Which compositor protocol drives the outputs. Exactly one is bound.
enum Backend {
    Ctm(HyprlandCtmControlManagerV1),
    Gamma(ZwlrGammaControlManagerV1),
}

struct Output {
    wl: wl_output::WlOutput,
    /// `wl_output.done` seen: the wlr protocol requires a fully initialized
    /// output before `get_gamma_control`.
    ready: bool,
    gamma: Option<ZwlrGammaControlV1>,
    gamma_size: u32,
    /// `failed`: the compositor refuses gamma for this output (or another
    /// client owns it). Never retry, it would fail forever.
    gamma_failed: bool,
}

struct Daemon {
    backend: Backend,
    outputs: HashMap<u32, Output>,
    /// Where the fade is heading (per-channel multipliers).
    target: [f64; 3],
    /// What is currently on screen; animated toward `target`.
    current: [f64; 3],
    /// Something changed that requires pushing the transform to the outputs.
    dirty: bool,
    /// A big jump is currently easing; slider steps must not snap it halfway.
    fading: bool,
    last_tick: std::time::Instant,
    /// Last time the transform was actually committed to the compositor.
    last_apply: std::time::Instant,
}

fn apply_all(daemon: &Daemon) {
    let [r, g, b] = daemon.current;
    match &daemon.backend {
        Backend::Ctm(manager) => {
            for output in daemon.outputs.values() {
                manager.set_ctm_for_output(&output.wl, r, 0.0, 0.0, 0.0, g, 0.0, 0.0, 0.0, b);
            }
            manager.commit();
        }
        Backend::Gamma(_) => {
            for output in daemon.outputs.values() {
                let (Some(control), true) = (&output.gamma, output.gamma_size >= 2) else {
                    continue;
                };
                let ramps = gamma_ramps(output.gamma_size, daemon.current);
                if let Some(fd) = gamma_fd(&ramps) {
                    control.set_gamma(fd.as_fd());
                }
            }
        }
    }
}

impl Daemon {
    /// Create the gamma-control object once an output is initialized. Requests
    /// are queued; `gamma_size` arrives with the next dispatch.
    fn ensure_gamma(&mut self, name: u32, qh: &QueueHandle<Self>) {
        let Backend::Gamma(manager) = &self.backend else {
            return;
        };
        let manager = manager.clone();
        let Some(output) = self.outputs.get_mut(&name) else {
            return;
        };
        if !output.ready || output.gamma.is_some() || output.gamma_failed {
            return;
        }
        output.gamma = Some(manager.get_gamma_control(&output.wl, qh, name));
    }
}

// The registry announces/removes outputs.
impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for Daemon {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _data: &GlobalListContents,
        _conn: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        match event {
            wl_registry::Event::Global {
                name,
                interface,
                version,
            } => {
                if interface == "wl_output" {
                    let wl: wl_output::WlOutput = registry.bind(name, version.min(4), qh, name);
                    state.outputs.insert(
                        name,
                        Output {
                            wl,
                            ready: false,
                            gamma: None,
                            gamma_size: 0,
                            gamma_failed: false,
                        },
                    );
                    state.dirty = true;
                }
            }
            wl_registry::Event::GlobalRemove { name } => {
                state.outputs.remove(&name);
                state.dirty = true;
            }
            _ => {}
        }
    }
}

impl Dispatch<HyprlandCtmControlManagerV1, ()> for Daemon {
    fn event(
        _state: &mut Self,
        _proxy: &HyprlandCtmControlManagerV1,
        _event: CtmEvent,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ZwlrGammaControlManagerV1, ()> for Daemon {
    fn event(
        _state: &mut Self,
        _proxy: &ZwlrGammaControlManagerV1,
        _event: GammaMgrEvent,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
    }
}

// wl_output user data is the registry name, so `done` can create the gamma
// control for the matching output.
impl Dispatch<wl_output::WlOutput, u32> for Daemon {
    fn event(
        state: &mut Self,
        _proxy: &wl_output::WlOutput,
        event: wl_output::Event,
        data: &u32,
        _conn: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        if let wl_output::Event::Done = event {
            if let Some(output) = state.outputs.get_mut(data) {
                output.ready = true;
            }
            state.ensure_gamma(*data, qh);
            state.dirty = true;
        }
    }
}

impl Dispatch<ZwlrGammaControlV1, u32> for Daemon {
    fn event(
        state: &mut Self,
        _proxy: &ZwlrGammaControlV1,
        event: GammaEvent,
        data: &u32,
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        match event {
            GammaEvent::GammaSize { size } => {
                if let Some(output) = state.outputs.get_mut(data) {
                    output.gamma_size = size;
                }
                state.dirty = true;
            }
            GammaEvent::Failed => {
                let size = state.outputs.get(data).map(|o| o.gamma_size).unwrap_or(0);
                if let Some(output) = state.outputs.get_mut(data) {
                    output.gamma = None;
                    output.gamma_failed = true;
                }
                eprintln!(
                    "qsnative nightlight: output {data} rejected gamma control (size {size})"
                );
            }
        }
    }
}

/// Bind Hyprland's CTM manager when present, else wlr-gamma (niri).
fn bind_backend(globals: &GlobalList, qh: &QueueHandle<Daemon>) -> Result<Backend, String> {
    if let Ok(manager) = globals.bind::<HyprlandCtmControlManagerV1, _, _>(qh, 1..=2, ()) {
        eprintln!("qsnative nightlight: backend hyprland_ctm_control_manager_v1");
        return Ok(Backend::Ctm(manager));
    }
    match globals.bind::<ZwlrGammaControlManagerV1, _, _>(qh, 1..=1, ()) {
        Ok(manager) => {
            eprintln!("qsnative nightlight: backend zwlr_gamma_control_manager_v1");
            Ok(Backend::Gamma(manager))
        }
        Err(e) => Err(format!(
            "no colour transform protocol (need hyprland_ctm_control_manager_v1 or \
             zwlr_gamma_control_manager_v1): {e:?}"
        )),
    }
}

// ── libc poll (no extra deps) ───────────────────────────────────────────────

#[repr(C)]
struct PollFd {
    fd: c_int,
    events: c_short,
    revents: c_short,
}

extern "C" {
    fn poll(fds: *mut PollFd, nfds: c_ulong, timeout: c_int) -> c_int;
}

const POLLIN: c_short = 0x0001;

/// Poll the given fds for readability, writing back their revents in place.
fn poll_fds(fds: &mut [PollFd], timeout_ms: i32) {
    if fds.is_empty() {
        return;
    }
    unsafe {
        poll(fds.as_mut_ptr(), fds.len() as c_ulong, timeout_ms);
    }
}

fn parse_cmd(line: &str) -> Option<[f64; 3]> {
    let line = line.trim();
    if line.is_empty() {
        return None;
    }
    // "<kelvin>|<gamma>"; kelvin 0 = off, gamma is a percentage (10..100).
    let (k, g) = line.split_once('|')?;
    let kelvin: u32 = k.trim().parse().ok()?;
    let gamma_pct: f64 = g.trim().parse().unwrap_or(100.0);
    let gamma = (gamma_pct / 100.0).clamp(0.1, 1.0);
    Some(target_for(kelvin, gamma))
}

/// Persistent daemon. Returns Ok if another daemon already owns the socket.
///
/// Holds one connection per QML shell (multiple `qs` instances are normal) and
/// applies every command to all outputs. A per-command connection model would
/// make QML's persistent Socket see a `PeerClosedError` on every write, so we
/// keep clients open and read lines from them.
pub fn daemon() -> Result<(), String> {
    let path = socket_path();

    // Single-instance guard: if someone already answers on the socket, a
    // daemon is alive and owns the transform. Do not start a second one.
    if UnixStream::connect(&path).is_ok() {
        return Ok(());
    }
    let _ = std::fs::remove_file(&path);
    let listener =
        UnixListener::bind(&path).map_err(|e| format!("bind {}: {e}", path.display()))?;
    listener
        .set_nonblocking(true)
        .map_err(|e| format!("set_nonblocking: {e}"))?;

    let conn = Connection::connect_to_env().map_err(|e| format!("connect wayland: {e}"))?;
    let (globals, mut event_queue) =
        registry_queue_init::<Daemon>(&conn).map_err(|e| format!("registry init: {e}"))?;
    let qh = event_queue.handle();

    let backend = match bind_backend(&globals, &qh) {
        Ok(backend) => backend,
        Err(e) => {
            // Never leave a socket file behind that nothing answers on: it
            // would make `ping` fail forever and respawn a daemon every start.
            let _ = std::fs::remove_file(&path);
            return Err(e);
        }
    };

    let mut outputs = HashMap::new();
    for g in globals.contents().clone_list() {
        if g.interface == "wl_output" {
            let wl: wl_output::WlOutput =
                globals
                    .registry()
                    .bind(g.name, g.version.min(4), &qh, g.name);
            outputs.insert(
                g.name,
                Output {
                    wl,
                    ready: false,
                    gamma: None,
                    gamma_size: 0,
                    gamma_failed: false,
                },
            );
        }
    }

    let mut state = Daemon {
        backend,
        outputs,
        target: [1.0; 3],
        current: [1.0; 3],
        dirty: true,
        fading: false,
        last_tick: std::time::Instant::now(),
        last_apply: std::time::Instant::now(),
    };

    // First roundtrip: wl_output.done -> create gamma controls.
    // Second: gamma_size -> push the initial table.
    for _ in 0..2 {
        if state.dirty {
            apply_all(&state);
            state.dirty = false;
        }
        conn.flush().map_err(|e| format!("flush: {e}"))?;
        event_queue
            .roundtrip(&mut state)
            .map_err(|e| format!("roundtrip: {e}"))?;
    }

    use std::os::fd::AsRawFd as _;
    let listener_fd = listener.as_raw_fd();

    eprintln!(
        "qsnative nightlight: daemon ready ({} outputs)",
        state.outputs.len()
    );

    let mut clients: Vec<UnixStream> = Vec::new();

    loop {
        // Accept every pending connection.
        while let Ok((stream, _)) = listener.accept() {
            let _ = stream.set_nonblocking(true);
            clients.push(stream);
        }

        let guard = match conn.prepare_read() {
            Some(g) => g,
            None => {
                if let Err(e) = event_queue.dispatch_pending(&mut state) {
                    eprintln!("qsnative nightlight: dispatch: {e}");
                    break;
                }
                continue;
            }
        };

        // Build a poll set: [wayland, listener, clients...].
        let wayland_fd = guard.connection_fd().as_raw_fd();
        let mut fds = Vec::with_capacity(clients.len() + 2);
        fds.push(PollFd {
            fd: wayland_fd,
            events: POLLIN,
            revents: 0,
        });
        fds.push(PollFd {
            fd: listener_fd,
            events: POLLIN,
            revents: 0,
        });
        for c in &clients {
            fds.push(PollFd {
                fd: c.as_raw_fd(),
                events: POLLIN,
                revents: 0,
            });
        }
        // Slider steps apply immediately; only big jumps (toggle, preset) ease.
        // While easing, never let `snap_small` truncate the fade into a jump.
        let dt = state.last_tick.elapsed().as_secs_f64();
        let animating = if state.fading {
            let moving = fade_step(&mut state.current, state.target, dt);
            state.fading = moving;
            moving
        } else if snap_small(&mut state.current, state.target) {
            true
        } else {
            state.fading = fade_step(&mut state.current, state.target, dt);
            state.fading
        };
        state.last_tick = std::time::Instant::now();
        if animating {
            state.dirty = true;
        }
        // Idle is a real block: nothing here needs a tick. A fade needs one
        // (MIN_FRAME gate below would otherwise stall a skipped commit), and a
        // pending commit needs exactly the rest of its gate.
        let wait_ms = if animating {
            20
        } else if state.dirty {
            let left = MIN_FRAME - state.last_apply.elapsed().as_secs_f64();
            (left * 1000.0).ceil().max(1.0) as i32
        } else {
            -1
        };
        poll_fds(&mut fds, wait_ms);

        // Service client commands (indices 2..).
        let mut dead: Vec<usize> = Vec::new();
        for (i, c) in clients.iter_mut().enumerate() {
            let revents = fds[i + 2].revents;
            if revents & (POLLIN | 0x0010 /* POLLHUP */ | 0x0008/* POLLERR */) == 0 {
                continue;
            }
            let mut buf = [0u8; 256];
            match c.read(&mut buf) {
                Ok(0) => dead.push(i),
                Ok(n) => {
                    if let Ok(text) = std::str::from_utf8(&buf[..n]) {
                        for line in text.lines() {
                            if line.trim() == "ping" {
                                let _ = c.write_all(b"pong\n");
                                continue;
                            }
                            if let Some(target) = parse_cmd(line) {
                                if target != state.target {
                                    state.target = target;
                                    state.dirty = true;
                                }
                                eprintln!(
                                    "qsnative nightlight: set target r={:.3} g={:.3} b={:.3}",
                                    target[0], target[1], target[2]
                                );
                            }
                        }
                    }
                }
                Err(_) => dead.push(i),
            }
        }
        for i in dead.into_iter().rev() {
            clients.swap_remove(i);
        }

        // Wayland events (output hotplug, gamma size, failures).
        if fds[0].revents & POLLIN != 0 {
            if let Err(e) = guard.read() {
                eprintln!("qsnative nightlight: wayland read: {e}");
                break;
            }
            if let Err(e) = event_queue.dispatch_pending(&mut state) {
                eprintln!("qsnative nightlight: dispatch: {e}");
                break;
            }
        }
        // Otherwise `guard` is dropped here, cancelling the prepared read.

        // Commit at most once per MIN_FRAME. Between commits the state keeps
        // easing, so a skipped frame just lands on the next one.
        if state.dirty && state.last_apply.elapsed().as_secs_f64() >= MIN_FRAME {
            apply_all(&state);
            state.dirty = false;
            state.last_apply = std::time::Instant::now();
            if let Err(e) = conn.flush() {
                eprintln!("qsnative nightlight: flush: {e}");
            }
        }
    }

    let _ = std::fs::remove_file(&path);
    Ok(())
}

/// One-shot client used by the `set` CLI: connect, send one line, exit.
pub fn set(args: &[String]) -> Result<(), String> {
    let kelvin: u32 = args
        .first()
        .ok_or("nightlight set: expected <kelvin> [gamma]")?
        .parse()
        .map_err(|_| "nightlight set: kelvin must be an integer".to_string())?;
    let gamma_pct: f64 = args
        .get(1)
        .map(|s| s.parse().unwrap_or(100.0))
        .unwrap_or(100.0);
    let cmd = format!("{}|{}\n", kelvin, gamma_pct);

    let path = socket_path();
    let mut stream = UnixStream::connect(&path)
        .map_err(|e| format!("connect {}: {e} (is the daemon running?)", path.display()))?;
    stream
        .write_all(cmd.as_bytes())
        .map_err(|e| format!("write: {e}"))?;
    let _ = stream.flush();
    Ok(())
}

/// Liveness probe: what the single-instance guard should have been.
/// `connect()` alone cannot tell a stale socket file from a live daemon;
/// `ping` only succeeds if someone actually answers with `pong`.
pub fn ping() -> Result<(), String> {
    let path = socket_path();
    let mut stream =
        UnixStream::connect(&path).map_err(|e| format!("connect {}: {e}", path.display()))?;
    stream
        .set_read_timeout(Some(std::time::Duration::from_millis(500)))
        .map_err(|e| format!("set timeout: {e}"))?;
    stream
        .write_all(b"ping\n")
        .map_err(|e| format!("write: {e}"))?;
    stream.flush().map_err(|e| format!("flush: {e}"))?;
    let mut buf = [0u8; 16];
    match stream.read(&mut buf) {
        Ok(n)
            if std::str::from_utf8(&buf[..n])
                .unwrap_or("")
                .contains("pong") =>
        {
            Ok(())
        }
        Ok(_) => Err("unexpected ping reply".into()),
        Err(e) => Err(format!("read: {e}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ramps_are_identity_when_off() {
        let ramps = gamma_ramps(256, [1.0; 3]);
        for ramp in &ramps {
            assert_eq!(ramp.len(), 256);
            assert_eq!(ramp[0], 0);
            assert_eq!(ramp[255], 65535);
            assert!(ramp.windows(2).all(|w| w[0] <= w[1]));
        }
    }

    #[test]
    fn warm_ramps_cut_blue_and_keep_red() {
        let ramps = gamma_ramps(1024, target_for(3000, 1.0));
        assert!(ramps[0][1023] > ramps[2][1023], "red must survive blue");
        assert_eq!(ramps[0][1023], 65535);
        for ramp in &ramps {
            assert!(ramp.windows(2).all(|w| w[0] <= w[1]));
        }
    }

    #[test]
    fn table_is_three_packed_ramps() {
        let ramps = gamma_ramps(4, [1.0; 3]);
        let bytes = gamma_table_bytes(&ramps);
        assert_eq!(bytes.len(), 3 * 4 * 2);
    }

    #[test]
    fn small_slider_steps_snap_and_big_jumps_do_not() {
        let mut current = [1.0, 1.0, 1.0];
        assert!(snap_small(&mut current, target_for(6000, 1.0)));
        assert_eq!(current, target_for(6000, 1.0));
        let warm = target_for(2700, 1.0);
        let mut untouched = warm;
        assert!(!snap_small(&mut untouched, [1.0; 3]), "toggle must fade");
        assert_eq!(untouched, warm, "big jump must be left for the fade");
    }

    #[test]
    fn fade_moves_monotonically_and_snaps_to_target() {
        let mut current = [1.0, 1.0, 1.0];
        let target = target_for(2700, 1.0);
        let mut previous = current;
        for _ in 0..200 {
            fade_step(&mut current, target, 0.02);
            for c in 0..3 {
                assert!(current[c] <= previous[c] + 1e-12, "must not overshoot");
            }
            previous = current;
            if current == target {
                break;
            }
        }
        assert_eq!(current, target, "fade must finish at the target");
        // And back to off.
        let mut back = current;
        for _ in 0..200 {
            if !fade_step(&mut back, [1.0; 3], 0.02) {
                break;
            }
        }
        assert_eq!(back, [1.0; 3]);
    }
}
