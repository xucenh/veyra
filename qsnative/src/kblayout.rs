//! Per-window keyboard layout for Hyprland (port of
//! coffebar/hyprland-per-window-layout, stdlib-only, no new deps).
//!
//! Listens on Hyprland's `.socket2.sock` and remembers the keyboard layout
//! per window address: refocusing a window restores the layout it last used
//! (`hyprctl switchxkblayout`). New windows get layout 0 unless
//! `~/.config/hyprland-per-window-layout/options.toml` maps their class to
//! another index. Runs as a thread of the merged `qsnative daemon`; a socket
//! with `ping`/`pong` keeps the single-instance guard + `ensure-daemon`
//! story identical to nightlight/clipboard.
//!
//! The QML side needs nothing: layout switches surface as Hyprland
//! `activelayout` events, which `KeyboardLayout.qml` already watches.

use std::collections::HashMap;
use std::io::{Read, Write};
use std::os::fd::AsRawFd;
use std::os::raw::{c_int, c_short, c_ulong};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::time::Duration;

// ── Paths ───────────────────────────────────────────────────────────────────

fn socket_path() -> PathBuf {
    if let Ok(p) = std::env::var("QSNATIVE_KBLAYOUT_SOCK") {
        return PathBuf::from(p);
    }
    // Per-shell instance dir: another quickshell process gets its own dir.
    crate::instance_dir().join("qsnative-kblayout.sock")
}

fn options_path() -> PathBuf {
    if let Ok(p) = std::env::var("QSNATIVE_KBLAYOUT_OPTIONS") {
        return PathBuf::from(p);
    }
    let home = std::env::var("HOME").unwrap_or_else(|_| ".".into());
    PathBuf::from(home).join(".config/hyprland-per-window-layout/options.toml")
}

/// Hyprland event socket, re-resolved on every (re)connect so a compositor
/// restart on a new signature is picked up without a daemon restart.
fn hypr_socket() -> Option<PathBuf> {
    let sig = std::env::var("HYPRLAND_INSTANCE_SIGNATURE").ok()?;
    if let Ok(rt) = std::env::var("XDG_RUNTIME_DIR") {
        let p = PathBuf::from(format!("{rt}/hypr/{sig}/.socket2.sock"));
        if std::fs::metadata(&p).is_ok() {
            return Some(p);
        }
    }
    // Backwards-compat fallback (same as upstream).
    Some(PathBuf::from(format!("/tmp/hypr/{sig}/.socket2.sock")))
}

// ── hyprctl ─────────────────────────────────────────────────────────────────

fn hyprctl(args: &[&str]) -> Result<String, String> {
    let out = std::process::Command::new("hyprctl")
        .args(args)
        .output()
        .map_err(|e| format!("spawn hyprctl: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        Err(format!("hyprctl {args:?}: {}", out.status))
    }
}

// ── Minimal parsing (stdlib only) ───────────────────────────────────────────

/// Keyboard names + first keyboard's `active_keymap` out of
/// `hyprctl devices -j`. Scoped to the `"keyboards"` array so mouse/tablet
/// names never pollute the switch list.
/// ponytail: hand scan assumes no quotes/brackets inside values; switch to
/// serde_json if hyprland ever emits those.
fn keyboard_names(devices: &str) -> (Vec<String>, Option<String>) {
    let mut names = Vec::new();
    let mut first_map: Option<String> = None;
    let start = match devices.find("\"keyboards\"") {
        Some(i) => i,
        None => return (names, None),
    };
    let mut i = match devices[start..].find('[') {
        Some(o) => start + o + 1,
        None => return (names, None),
    };
    let b = devices.as_bytes();
    let mut depth = 1i32;
    while i < b.len() && depth > 0 {
        match b[i] {
            b'[' => {
                depth += 1;
                i += 1;
            }
            b']' => {
                depth -= 1;
                i += 1;
            }
            b'"' => {
                let rel = match devices[i + 1..].find('"') {
                    Some(o) => o,
                    None => break,
                };
                let token = &devices[i + 1..i + 1 + rel];
                i = i + 1 + rel + 1;
                if token != "name" && token != "active_keymap" {
                    continue;
                }
                while i < b.len() && (b[i].is_ascii_whitespace() || b[i] == b':') {
                    i += 1;
                }
                if b.get(i) != Some(&b'"') {
                    continue;
                }
                let rel = match devices[i + 1..].find('"') {
                    Some(o) => o,
                    None => break,
                };
                let val = &devices[i + 1..i + 1 + rel];
                i = i + 1 + rel + 1;
                if token == "name" {
                    if !val.contains("wlr_virtual_keyboard")
                        && !val.contains("yubikey")
                        && !names.iter().any(|n| n == val)
                    {
                        names.push(val.to_string());
                    }
                } else if first_map.is_none() && !val.is_empty() {
                    first_map = Some(val.to_string());
                }
            }
            _ => i += 1,
        }
    }
    (names, first_map)
}

/// `keyboards = [...]` plus `N = ["class", ...]` rows. Section headers and
/// everything else are ignored, so this accepts upstream's options.toml as-is.
/// ponytail: `#` inside a quoted string would cut the line early; full TOML
/// needs a real parser.
fn read_options() -> (Vec<String>, HashMap<u16, Vec<String>>) {
    let mut kbs = Vec::new();
    let mut defs: HashMap<u16, Vec<String>> = HashMap::new();
    let Ok(text) = std::fs::read_to_string(options_path()) else {
        return (kbs, defs);
    };
    for raw in text.lines() {
        let line = raw.split('#').next().unwrap_or("").trim();
        if line.is_empty() {
            continue;
        }
        let mut quoted = Vec::new();
        let mut rest = line;
        while let Some(a) = rest.find('"') {
            let after = &rest[a + 1..];
            let Some(b) = after.find('"') else { break };
            quoted.push(after[..b].to_string());
            rest = &after[b + 1..];
        }
        if line.to_lowercase().starts_with("keyboards") {
            kbs.extend(quoted);
        } else if line.starts_with(|c: char| c.is_ascii_digit()) {
            if let Some(eq) = line.find('=') {
                if let Ok(n) = line[..eq].trim().parse::<u16>() {
                    defs.entry(n).or_default().extend(quoted);
                }
            }
        }
    }
    (kbs, defs)
}

// ── State + events (ported from upstream hyprland_event.rs) ─────────────────

struct Kb {
    windows: HashMap<String, u16>,
    layouts: Vec<String>,
    keyboards: Vec<String>,
    active_window: String,
    active_class: String,
    active_layout: u16,
    defaults: HashMap<u16, Vec<String>>,
}

fn change_layout(st: &mut Kb, index: u16) {
    if st.keyboards.is_empty() {
        return;
    }
    st.active_layout = index;
    let idx = index.to_string();
    let mut trash = Vec::new();
    for (i, kb) in st.keyboards.iter().enumerate() {
        if kb.contains("yubikey") {
            continue;
        }
        if let Err(e) = hyprctl(&["switchxkblayout", "--", kb, &idx]) {
            eprintln!("qsnative kblayout: dropping keyboard {kb}: {e}");
            trash.push(i);
        }
    }
    for i in trash.into_iter().rev() {
        st.keyboards.remove(i);
    }
}

fn debug_on() -> bool {
    // Off by default: `activelayout` fires once PER KEYBOARD per switch, so
    // an unconditional log line turns every manual switch into a 10-line
    // burst. Enable with QSNATIVE_KBLAYOUT_DEBUG=1 when tracing.
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| std::env::var("QSNATIVE_KBLAYOUT_DEBUG").is_ok())
}

fn event(st: &mut Kb, name: &str, data: &str) {
    if debug_on() {
        eprintln!("qsnative kblayout: {name}>>{data}");
    }
    match name {
        "activewindow" => {
            // `class,title...` — class only (upstream commits nothing here;
            // the save happens on `activelayout`, see below).
            st.active_class = data.split(',').next().unwrap_or("").to_string();
        }
        "activewindowv2" => {
            if data.is_empty() {
                return;
            }
            let addr = format!("0x{data}");
            st.active_window = addr.clone();
            if let Some(&idx) = st.windows.get(&addr) {
                if st.active_layout != idx {
                    change_layout(st, idx);
                }
                return;
            }
            // New window: class-configured default wins, else layout 0.
            // Borrow ends before the insert below (NLL would otherwise
            // refuse the &mut while `&st.defaults` is iterated).
            let mut found = None;
            for (idx, classes) in &st.defaults {
                if classes
                    .iter()
                    .any(|wc| st.active_class.split(',').any(|c| c == wc))
                {
                    found = Some(*idx);
                    break;
                }
            }
            let idx = found.unwrap_or(0);
            st.windows.insert(addr, idx);
            if st.active_layout != idx {
                change_layout(st, idx);
            }
        }
        "closewindow" => {
            st.windows.remove(&format!("0x{data}"));
        }
        "activelayout" => {
            // `keyboard,Layout Long Name`
            let Some((kb, layout)) = data.split_once(',') else {
                return;
            };
            if kb.contains("wlr_virtual_keyboard_v") {
                return;
            }
            if !st.keyboards.iter().any(|k| k == kb) {
                st.keyboards.push(kb.to_string());
            }
            if !st.layouts.iter().any(|l| l == layout) {
                st.layouts.push(layout.to_string());
            }
            let idx = st.layouts.iter().position(|l| l == layout).unwrap() as u16;
            // Manual switch: save against the currently focused window at
            // once, like upstream. (A focus change landing mid-burst stamps
            // the tail of the burst onto the new window — human-speed rare,
            // upstream accepts it too.)
            if st.active_layout == idx {
                return;
            }
            st.active_layout = idx;
            st.windows.insert(st.active_window.clone(), idx);
        }
        _ => {}
    }
}

// ── libc poll (same hand-declared pattern as nightlight, no new deps) ───────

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

/// Block until one of `fds` speaks, or `timeout_ms` (-1 = forever).
fn poll_any(fds: &mut [PollFd], timeout_ms: i32) -> bool {
    if fds.is_empty() {
        return false;
    }
    unsafe { poll(fds.as_mut_ptr(), fds.len() as c_ulong, timeout_ms) > 0 }
}

/// Accept pending clients + answer `ping` with `pong`. Nonblocking reads, so
/// this doubles as the wait-path keepalive while Hyprland is unreachable.
fn serve_clients(listener: &UnixListener, clients: &mut Vec<UnixStream>) {
    while let Ok((s, _)) = listener.accept() {
        let _ = s.set_nonblocking(true);
        clients.push(s);
    }
    let mut dead = Vec::new();
    for (i, c) in clients.iter_mut().enumerate() {
        let mut buf = [0u8; 64];
        match c.read(&mut buf) {
            Ok(0) => dead.push(i),
            Ok(n) => {
                if std::str::from_utf8(&buf[..n])
                    .unwrap_or("")
                    .contains("ping")
                {
                    let _ = c.write_all(b"pong\n");
                }
            }
            Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {}
            Err(_) => dead.push(i),
        }
    }
    for i in dead.into_iter().rev() {
        clients.swap_remove(i);
    }
}

// ── Daemon ──────────────────────────────────────────────────────────────────

/// Persistent daemon. Returns Ok if another daemon already owns the socket
/// (the merged-daemon thread then parks, same as nightlight/clipboard).
/// Never exits fatally: Hyprland being absent at boot or dying later just
/// means reconnect-wait, so the merged process (and its other sockets)
/// survives.
pub fn daemon() -> Result<(), String> {
    let path = socket_path();
    if UnixStream::connect(&path).is_ok() {
        return Ok(());
    }
    let _ = std::fs::remove_file(&path);
    let listener =
        UnixListener::bind(&path).map_err(|e| format!("bind {}: {e}", path.display()))?;
    listener
        .set_nonblocking(true)
        .map_err(|e| format!("set_nonblocking: {e}"))?;

    let (opt_kbs, defaults) = read_options();
    let mut st = Kb {
        windows: HashMap::new(),
        layouts: Vec::new(),
        keyboards: opt_kbs,
        active_window: String::new(),
        active_class: String::new(),
        active_layout: 0,
        defaults,
    };

    // Seed keyboards + layout 0 from hyprctl (retry ~30s like upstream, but a
    // timeout only means starting undiscovered — `activelayout` events fill
    // both lists on the go).
    let mut attempt = 0;
    loop {
        match hyprctl(&["devices", "-j"]) {
            Ok(out) => {
                let (names, first) = keyboard_names(&out);
                for n in names {
                    if !st.keyboards.iter().any(|k| k == &n) {
                        st.keyboards.push(n);
                    }
                }
                if let Some(m) = first {
                    if !st.layouts.iter().any(|l| l == &m) {
                        st.layouts.push(m);
                    }
                }
                break;
            }
            Err(_) => {
                attempt += 1;
                if attempt >= 30 {
                    eprintln!(
                        "qsnative kblayout: hyprctl unreachable after 30s, continuing undiscovered"
                    );
                    break;
                }
                std::thread::sleep(Duration::from_secs(1));
            }
        }
    }

    eprintln!(
        "qsnative kblayout: ready ({} keyboards)",
        st.keyboards.len()
    );
    let mut clients: Vec<UnixStream> = Vec::new();
    let mut hypr: Option<UnixStream> = None;
    let mut pending: Vec<u8> = Vec::new();

    loop {
        serve_clients(&listener, &mut clients);

        if hypr.is_none() {
            match hypr_socket().and_then(|p| UnixStream::connect(p).ok()) {
                Some(s) => {
                    let _ = s.set_nonblocking(true);
                    hypr = Some(s);
                    pending.clear();
                    eprintln!("qsnative kblayout: connected to hyprland");
                }
                None => {
                    std::thread::sleep(Duration::from_secs(1));
                    continue;
                }
            }
        }

        let fd = hypr.as_ref().unwrap().as_raw_fd();
        // Watch the shell's clients too, then block: hyprland events and client
        // commands are the only two things that can change anything here, so a
        // 500 ms tick would just be a wakeup with no work behind it.
        let mut fds = vec![PollFd {
            fd,
            events: POLLIN,
            revents: 0,
        }];
        for c in &clients {
            fds.push(PollFd {
                fd: c.as_raw_fd(),
                events: POLLIN,
                revents: 0,
            });
        }
        if !poll_any(&mut fds, -1) {
            continue;
        }
        let hypr_ready = fds[0].revents & POLLIN != 0;
        if !hypr_ready {
            // A client command only: `serve_clients` at the top of the loop
            // answers it, nothing to read from hyprland.
            continue;
        }

        // Drain everything available; lines are `name>>data\n`. A trailing
        // partial line waits in `pending` for the rest on the next wakeup.
        let mut gone = false;
        loop {
            let mut chunk = [0u8; 4096];
            match hypr.as_mut().unwrap().read(&mut chunk) {
                Ok(0) => {
                    gone = true;
                    break;
                }
                Ok(n) => pending.extend_from_slice(&chunk[..n]),
                Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                Err(_) => {
                    gone = true;
                    break;
                }
            }
        }
        while let Some(pos) = pending.iter().position(|&b| b == b'\n') {
            let line: Vec<u8> = pending.drain(..=pos).collect();
            let text = String::from_utf8_lossy(&line);
            if let Some((name, data)) = text.trim_end().split_once(">>") {
                event(&mut st, name, data);
            }
        }
        if gone {
            eprintln!("qsnative kblayout: hyprland socket closed, reconnecting");
            hypr = None;
        }
    }
}

/// Liveness probe: only a live daemon answers `pong`; a stale socket file
/// fails here (same reason as nightlight/clipboard `ping`).
pub fn ping() -> Result<(), String> {
    let path = socket_path();
    let mut stream =
        UnixStream::connect(&path).map_err(|e| format!("connect {}: {e}", path.display()))?;
    stream
        .set_read_timeout(Some(Duration::from_millis(500)))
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
