use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::thread;
use std::time::{Duration, SystemTime};

mod clipboard;
mod kblayout;
mod nightlight;
mod settings;

const DEFAULT_REL: &str = ".config/quickshell/matugen.colors";
const WALLPAPER_REL: &str = ".config/quickshell/wallpaper.state";
const POLL: Duration = Duration::from_millis(1000);
const TARGET: &str = "colors";
const FUNC: &str = "update";

fn home() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/root".into()))
}

fn colors_path() -> PathBuf {
    if let Ok(p) = env::var("QSNATIVE_COLORS") {
        return PathBuf::from(p);
    }
    home().join(DEFAULT_REL)
}

fn wallpaper_path() -> PathBuf {
    if let Ok(p) = env::var("QSNATIVE_WALLPAPER") {
        return PathBuf::from(p);
    }
    home().join(WALLPAPER_REL)
}

fn parse(text: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let Some((name, value)) = line.split_once(':') {
            let name = name.trim();
            let value = value.trim();
            if !name.is_empty() && !value.is_empty() {
                out.push((name.to_string(), value.to_string()));
            }
        }
    }
    out
}

fn to_json(pairs: &[(String, String)]) -> String {
    let mut s = String::from("{");
    for (i, (k, v)) in pairs.iter().enumerate() {
        if i > 0 {
            s.push(',');
        }
        s.push('"');
        s.push_str(k);
        s.push_str("\":\"");
        s.push_str(v);
        s.push('"');
    }
    s.push('}');
    s
}

fn read_json() -> Result<String, String> {
    let path = colors_path();
    let text = fs::read_to_string(&path).map_err(|e| format!("read {}: {e}", path.display()))?;
    let pairs = parse(&text);
    if pairs.is_empty() {
        return Err(format!("no colors parsed from {}", path.display()));
    }
    Ok(to_json(&pairs))
}

fn push(json: &str) -> Result<(), String> {
    let status = Command::new("qs")
        .args(["ipc", "call", TARGET, FUNC, json])
        .status()
        .map_err(|e| format!("spawn qs: {e}"))?;
    if status.success() {
        Ok(())
    } else {
        Err(format!("qs ipc call failed: {status}"))
    }
}

fn cmd_read() -> Result<(), String> {
    println!("{}", read_json()?);
    Ok(())
}

fn cmd_send() -> Result<(), String> {
    push(&read_json()?)
}

fn mtime(path: &PathBuf) -> Option<SystemTime> {
    fs::metadata(path).ok().and_then(|m| m.modified().ok())
}

fn cmd_watch() -> Result<(), String> {
    let path = colors_path();
    let mut last = mtime(&path);
    if last.is_none() {
        eprintln!("qsnative watch: waiting for {}", path.display());
    }
    loop {
        thread::sleep(POLL);
        let now = mtime(&path);
        if now != last {
            last = now;
            if now.is_none() {
                continue;
            }
            match read_json().and_then(|j| push(&j)) {
                Ok(()) => eprintln!("qsnative watch: pushed colors"),
                Err(e) => eprintln!("qsnative watch: {e}"),
            }
        }
    }
}

fn spawn_detached_daemon() -> Result<(), String> {
    // Detached spawn: double-fork + setsid so the daemon is reparented to
    // init, NOT a child of the shell. A QML `Process { running: true }`
    // daemon dies with every shell reload (both `qs` and `quickshell --reload`
    // tear down child processes), which was the alternating empty-state bug.
    let exe = env::current_exe().map_err(|e| format!("current_exe: {e}"))?;
    let mut cmd = Command::new(exe);
    cmd.args(["daemon"]);
    cmd.stdin(std::process::Stdio::null());
    cmd.stdout(std::process::Stdio::null());
    cmd.stderr(std::process::Stdio::null());
    // SAFETY: pre_exec runs in the forked child before exec; setsid()+fork()
    // detach it into a new session so shell exit can never signal it.
    unsafe {
        use std::os::unix::process::CommandExt;
        cmd.pre_exec(|| {
            if libc_setsid() < 0 {
                return Err(std::io::Error::last_os_error());
            }
            match libc_fork() {
                0 => Ok(()),                         // grandchild: the real daemon, reparented to init
                n if n > 0 => std::process::exit(0), // middle child exits at once
                _ => Err(std::io::Error::last_os_error()),
            }
        });
    }
    let mut child = cmd.spawn().map_err(|e| format!("spawn daemon: {e}"))?;
    child.wait().map_err(|e| format!("wait daemon: {e}"))?;
    Ok(())
}

fn is_niri() -> bool {
    env::var("NIRI_SOCKET")
        .map(|v| !v.trim().is_empty())
        .unwrap_or(false)
}

fn ensure_daemon(kind: &str) -> Result<(), String> {
    // Ping first: only a live daemon answers `pong`. A stale socket file
    // (previous daemon killed mid-reload before unlinking) fails the ping.
    // Compat shim: one daemon now owns every socket, so any dead subsystem
    // spawns the whole merged daemon.
    //
    // kblayout drives `hyprctl`, which does not exist outside Hyprland: its
    // socket can never appear on niri, so a request is a no-op instead of a
    // spawn loop. nightlight works on both (CTM on Hyprland, wlr-gamma on
    // niri), so it is always spawned.
    if is_niri() && kind == "kblayout" {
        return Ok(());
    }
    let alive = match kind {
        "nightlight" => nightlight::ping(),
        "clipboard" => clipboard::ping(),
        "kblayout" => kblayout::ping(),
        other => {
            return Err(format!(
                "unknown daemon {other:?} (nightlight|clipboard|kblayout)"
            ))
        }
    };
    if alive.is_ok() {
        return Ok(());
    }
    spawn_detached_daemon()
}

fn ensure_all() -> Result<(), String> {
    // The normal boot path: the single daemon owns this session's sockets, so
    // spawn it (detached) when any of them is dead. A niri session has no
    // kblayout socket (hyprctl does not exist there); requiring it would
    // respawn a daemon on every shell start for a socket that can never come
    // up. nightlight exists on both compositors.
    let alive = clipboard::ping().is_ok()
        && nightlight::ping().is_ok()
        && (is_niri() || kblayout::ping().is_ok());
    if alive {
        return Ok(());
    }
    spawn_detached_daemon()
}

/// Merged daemon: watch + nightlight + clipboard as threads in ONE process.
/// Each subsystem keeps its own socket, protocol, Wayland connection, poll
/// loop, and single-instance guard — only the process is shared, so a
/// crash/debug story per subsystem is unchanged.
///
/// The Hyprland-only subsystem (kblayout = hyprctl) is not started on a niri
/// session: it cannot bind what it needs and would only log failures.
/// nightlight runs on both (CTM on Hyprland, wlr-gamma-control on niri). A
/// subsystem that fails ANY other way
/// parks its own thread instead of killing the process, so a broken
/// compositor-specific subsystem can never take clipboard history down with it.
fn cmd_daemon() -> Result<(), String> {
    let mut workers: Vec<(&str, fn() -> Result<(), String>)> = vec![
        ("watch", cmd_watch),
        ("settings-watch", settings::watch),
        ("clipboard", clipboard::daemon),
    ];
    workers.push(("nightlight", nightlight::daemon));
    if !is_niri() {
        workers.push(("kblayout", kblayout::daemon));
    }
    let mut handles = Vec::new();
    for (name, run) in workers {
        handles.push(thread::spawn(move || {
            match run() {
                Ok(()) => eprintln!(
                    "qsnative daemon/{name}: not owner or loop ended; parking thread"
                ),
                Err(e) => eprintln!(
                    "qsnative daemon/{name}: fatal: {e}; parking thread (other subsystems keep running)"
                ),
            }
            // Park instead of returning/exiting: the surviving subsystems keep
            // running in this process.
            loop {
                thread::sleep(Duration::from_secs(3600));
            }
        }));
    }
    for h in handles {
        let _ = h.join();
    }
    Ok(())
}

extern "C" {
    fn setsid() -> i32;
    fn fork() -> i32;
}

fn libc_setsid() -> i32 {
    unsafe { setsid() }
}

fn libc_fork() -> i32 {
    unsafe { fork() }
}

fn wallpaper_get() -> Result<(), String> {
    let path = wallpaper_path();
    match fs::read_to_string(&path) {
        Ok(s) => {
            println!("{}", s.trim());
            Ok(())
        }
        Err(_) => Ok(()),
    }
}

fn wallpaper_set(value: &str) -> Result<(), String> {
    let path = wallpaper_path();
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("mkdir {}: {e}", dir.display()))?;
    }
    fs::write(&path, value).map_err(|e| format!("write {}: {e}", path.display()))
}

fn main() {
    let mode = env::args().nth(1).unwrap_or_else(|| "read".into());
    let result = match mode.as_str() {
        "read" => cmd_read(),
        "send" => cmd_send(),
        "watch" => cmd_watch(),
        "daemon" => cmd_daemon(),
        "ensure-daemon" => ensure_all(),
        "wallpaper" => match env::args().nth(2).as_deref() {
            Some("get") => wallpaper_get(),
            Some("set") => match env::args().nth(3) {
                Some(v) => wallpaper_set(&v),
                None => Err("wallpaper set: missing path".into()),
            },
            other => Err(format!("unknown wallpaper mode {other:?} (get|set)")),
        },
        "nightlight" => match env::args().nth(2).as_deref() {
            Some("daemon") => nightlight::daemon(),
            Some("ping") => nightlight::ping(),
            Some("set") => {
                let args: Vec<String> = env::args().skip(3).collect();
                nightlight::set(&args)
            }
            other => Err(format!(
                "unknown nightlight mode {other:?} (daemon|ping|set <kelvin> [gamma])"
            )),
        },
        "clipboard" => match env::args().nth(2).as_deref() {
            Some("daemon") => clipboard::daemon(),
            Some("ping") => clipboard::ping(),
            other => Err(format!("unknown clipboard mode {other:?} (daemon|ping)")),
        },
        "kblayout" => match env::args().nth(2).as_deref() {
            Some("daemon") => kblayout::daemon(),
            Some("ping") => kblayout::ping(),
            other => Err(format!("unknown kblayout mode {other:?} (daemon|ping)")),
        },
        "settings" => match env::args().nth(2).as_deref() {
            Some("get") => settings::get(),
            Some("set") => match env::args().nth(3) {
                Some(v) => settings::set(&v),
                None => Err("settings set: missing JSON".into()),
            },
            other => Err(format!("unknown settings mode {other:?} (get|set)")),
        },
        "ensure" => match env::args().nth(2).as_deref() {
            Some(kind @ ("nightlight" | "clipboard" | "kblayout")) => ensure_daemon(kind),
            other => Err(format!("unknown ensure target {other:?} (nightlight|clipboard|kblayout)")),
        },
        other => Err(format!(
            "unknown mode '{other}' (read|send|watch|daemon|wallpaper|nightlight|clipboard|kblayout|settings|ensure|ensure-daemon)"
        )),
    };
    if let Err(e) = result {
        eprintln!("qsnative: {e}");
        std::process::exit(1);
    }
}
