//! Native blue-light filter for Hyprland.
//!
//! Hyprland exposes the privileged `hyprland_ctm_control_manager_v1` protocol,
//! which lets a client set a 3x3 color-transform matrix per `wl_output`. This
//! is exactly the mechanism `hyprsunset` uses; we bind it directly so no
//! external tool or screen shader is involved.
//!
//! The filter (CTM) stays applied only while the binding client is alive, so
//! this runs as a persistent daemon. It listens on a Unix socket for state
//! changes from the QML side and reapplies the matrix to every output. A
//! single-instance guard keeps reloads of the shell from stacking daemons
//! (which would reset the CTM when one of them exits).

use std::collections::HashMap;
use std::io::{Read, Write};
use std::os::raw::{c_int, c_short, c_ulong};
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

use hyprland_ctm::hyprland_ctm_control_manager_v1::{Event as CtmEvent, HyprlandCtmControlManagerV1};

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

/// Build the 3x3 row-major CTM. `kelvin == 0` means "off" (identity). `gamma`
/// is a uniform multiplier in 0..1 applied after the white-point shift.
pub fn ctm_for(kelvin: u32, gamma: f64) -> [f64; 9] {
    if kelvin == 0 {
        return [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
    }
    let w = matrix_for_kelvin(kelvin);
    [
        w[0] * gamma,
        0.0,
        0.0,
        0.0,
        w[1] * gamma,
        0.0,
        0.0,
        0.0,
        w[2] * gamma,
    ]
}

// ── Socket path / state ─────────────────────────────────────────────────────

fn socket_path() -> PathBuf {
    if let Ok(p) = std::env::var("QSNATIVE_NIGHTLIGHT_SOCK") {
        return PathBuf::from(p);
    }
    let runtime = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into());
    PathBuf::from(runtime).join("qsnative-nightlight.sock")
}

#[derive(Clone, Copy)]
struct CtmState {
    kelvin: u32,
    gamma: f64,
}

impl CtmState {
    fn matrix(self) -> [f64; 9] {
        ctm_for(self.kelvin, self.gamma)
    }
}

// ── Daemon ──────────────────────────────────────────────────────────────────

struct Daemon {
    manager: HyprlandCtmControlManagerV1,
    outputs: HashMap<u32, wl_output::WlOutput>,
    state: CtmState,
}

fn apply_all(daemon: &Daemon) {
    let m = daemon.state.matrix();
    for output in daemon.outputs.values() {
        daemon.manager.set_ctm_for_output(
            output, m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8],
        );
    }
    daemon.manager.commit();
}

// The registry announces/removes outputs. Every other interface we bind (the
// CTM manager, wl_output) has no events we care about.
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
                    let output: wl_output::WlOutput =
                        registry.bind(name, version.min(4), qh, ());
                    state.outputs.insert(name, output);
                    // Apply the current filter to the newly hotplugged output.
                    apply_all(state);
                }
            }
            wl_registry::Event::GlobalRemove { name } => {
                state.outputs.remove(&name);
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

impl Dispatch<wl_output::WlOutput, ()> for Daemon {
    fn event(
        _state: &mut Self,
        _proxy: &wl_output::WlOutput,
        _event: wl_output::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
    }
}

fn bind_ctm_manager(
    globals: &GlobalList,
    qh: &QueueHandle<Daemon>,
) -> Result<HyprlandCtmControlManagerV1, String> {
    globals
        .bind::<HyprlandCtmControlManagerV1, _, _>(qh, 1..=2, ())
        .map_err(|e| format!("bind hyprland_ctm_control_manager_v1: {e:?}"))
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

fn parse_cmd(line: &str) -> Option<CtmState> {
    let line = line.trim();
    if line.is_empty() {
        return None;
    }
    // "<kelvin>|<gamma>"; kelvin 0 = off, gamma is a percentage (10..100).
    let (k, g) = line.split_once('|')?;
    let kelvin: u32 = k.trim().parse().ok()?;
    let gamma_pct: f64 = g.trim().parse().unwrap_or(100.0);
    let gamma = (gamma_pct / 100.0).clamp(0.1, 1.0);
    Some(CtmState { kelvin, gamma })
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
    // daemon is alive and owns the CTM. Do not start a second one.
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

    let manager = bind_ctm_manager(&globals, &qh)?;

    let mut outputs = HashMap::new();
    for g in globals.contents().clone_list() {
        if g.interface == "wl_output" {
            let output: wl_output::WlOutput =
                globals.registry().bind(g.name, g.version.min(4), &qh, ());
            outputs.insert(g.name, output);
        }
    }

    let mut state = Daemon {
        manager,
        outputs,
        state: CtmState { kelvin: 0, gamma: 1.0 },
    };

    apply_all(&state);
    conn.flush().map_err(|e| format!("flush: {e}"))?;
    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("roundtrip: {e}"))?;

    use std::os::fd::AsRawFd;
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
        fds.push(PollFd { fd: wayland_fd, events: POLLIN, revents: 0 });
        fds.push(PollFd { fd: listener_fd, events: POLLIN, revents: 0 });
        for c in &clients {
            fds.push(PollFd { fd: c.as_raw_fd(), events: POLLIN, revents: 0 });
        }
        poll_fds(&mut fds, 50);

        // Service client commands (indices 2..).
        let mut changed = false;
        let mut dead: Vec<usize> = Vec::new();
        for (i, c) in clients.iter_mut().enumerate() {
            let revents = fds[i + 2].revents;
            if revents & (POLLIN | 0x0010 /* POLLHUP */ | 0x0008 /* POLLERR */) == 0 {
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
                            if let Some(s) = parse_cmd(line) {
                                state.state = s;
                                changed = true;
                                eprintln!(
                                    "qsnative nightlight: set kelvin={} gamma={:.2}",
                                    s.kelvin, s.gamma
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
        if changed {
            apply_all(&state);
            if let Err(e) = conn.flush() {
                eprintln!("qsnative nightlight: flush: {e}");
            }
        }

        // Wayland events (output hotplug).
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
    let mut stream = UnixStream::connect(&path)
        .map_err(|e| format!("connect {}: {e}", path.display()))?;
    stream
        .set_read_timeout(Some(std::time::Duration::from_millis(500)))
        .map_err(|e| format!("set timeout: {e}"))?;
    stream
        .write_all(b"ping\n")
        .map_err(|e| format!("write: {e}"))?;
    stream.flush().map_err(|e| format!("flush: {e}"))?;
    let mut buf = [0u8; 16];
    match stream.read(&mut buf) {
        Ok(n) if std::str::from_utf8(&buf[..n]).unwrap_or("").contains("pong") => Ok(()),
        Ok(_) => Err("unexpected ping reply".into()),
        Err(e) => Err(format!("read: {e}")),
    }
}
