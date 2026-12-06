use std::env;
use std::fs;
use std::fs::File;
use std::os::unix::io::AsRawFd;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU32, Ordering};
use std::thread;
use std::time::Duration;

mod agents;
mod clipboard;
mod colors;
mod control;
mod desktop;
mod dwl;
mod kblayout;
mod kitty;
mod look;
mod mime;
mod mullvad;
mod nightlight;
mod settings;
mod store;
mod wallpapers;
mod watch;

const WALLPAPER_REL: &str = ".config/quickshell/wallpaper.state";

/// PID of the quickshell process this veyra belongs to (0 = unknown, legacy
/// global paths). Set from `daemon <pid>` / `ensure-daemon <pid>`; a one-shot
/// CLI can also pass it via `VEYRA_INSTANCE`.
static SHELL_PID: AtomicU32 = AtomicU32::new(0);

pub fn shell_pid() -> Option<u32> {
    let pid = SHELL_PID.load(Ordering::Relaxed);
    if pid != 0 {
        return Some(pid);
    }
    env::var("VEYRA_INSTANCE").ok().and_then(|v| v.parse().ok())
}

fn parse_pid(arg: Option<String>) -> Option<u32> {
    arg.and_then(|v| v.parse::<u32>().ok()).filter(|p| *p != 0)
}

fn runtime_dir() -> PathBuf {
    PathBuf::from(env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into()))
}

fn instance_dir_for(pid: Option<u32>) -> PathBuf {
    match pid {
        Some(pid) => runtime_dir().join(format!("veyra-{pid}")),
        None => runtime_dir(),
    }
}

/// Runtime directory of THIS shell's veyra instance. Sockets live here, so
/// two quickshell processes (this config + another project's) never share or
/// fight over a socket: each pair owns `$XDG_RUNTIME_DIR/veyra-<qs-pid>/`.
/// No pid known (manual CLI) falls back to the old global paths.
pub fn instance_dir() -> PathBuf {
    instance_dir_for(shell_pid())
}

/// Remove instance dirs of shells that are no longer alive. The daemon exits
/// via `std::process::exit` (its sockets cannot be unlinked there without
/// signalling every thread), so this is the only cleanup point. Live shells —
/// including a second quickshell project — are left untouched.
fn prune_stale_instances() {
    let Ok(entries) = fs::read_dir(runtime_dir()) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(pid) = name
            .to_str()
            .and_then(|n| n.strip_prefix("veyra-"))
            .and_then(|rest| rest.parse::<u32>().ok())
        else {
            continue;
        };
        if shell_pid() != Some(pid) && !Path::new(&format!("/proc/{pid}")).exists() {
            let _ = fs::remove_dir_all(entry.path());
        }
    }
}

fn home() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/root".into()))
}

/// Log rules the launcher must pass on every start. `//@ pragma Env` in
/// shell.qml is applied too late for QT_LOGGING_RULES, so the only working
/// place for the SNI watcher mute is the launch command itself.
const SHELL_LOG_RULES: &str = "quickshell.service.sni.watcher.warning=false";

fn config_dirs() -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    match env::var_os("XDG_CONFIG_HOME") {
        Some(v) => dirs.push(PathBuf::from(v)),
        None => dirs.push(home().join(".config")),
    }
    if let Some(list) = env::var_os("XDG_CONFIG_DIRS") {
        dirs.extend(
            list.to_string_lossy()
                .split(':')
                .filter(|s| !s.is_empty())
                .map(PathBuf::from),
        );
    } else {
        dirs.push(PathBuf::from("/etc/xdg"));
    }
    dirs
}

/// Locate this shell's QML root:
///   1. `VEYRA_SHELL_DIR` (explicit override),
///   2. the checkout this binary lives in (`<repo>/veyra/target/<profile>/veyra`),
///   3. a `veyra` config dir, then the legacy `quickshell` one, under the XDG
///      config dirs.
///
/// The checkout itself stays `~/.config/quickshell/shell.qml`: quickshell
/// resolves that exact path for the default config and for `qs ipc` (the key
/// bindings), so the project name lives on the binary, not the folder.
fn shell_dir() -> Result<PathBuf, String> {
    if let Some(dir) = env::var_os("VEYRA_SHELL_DIR") {
        let dir = PathBuf::from(dir);
        if dir.join("shell.qml").is_file() {
            return Ok(dir);
        }
        return Err(format!(
            "VEYRA_SHELL_DIR={} contains no shell.qml",
            dir.display()
        ));
    }
    if let Ok(exe) = env::current_exe() {
        for anc in exe.ancestors().skip(1) {
            if anc.join("shell.qml").is_file() && anc.join("veyra").is_dir() {
                return Ok(anc.to_path_buf());
            }
        }
    }
    for base in config_dirs() {
        for name in ["veyra", "quickshell"] {
            let dir = base.join(name);
            if dir.join("shell.qml").is_file() {
                return Ok(dir);
            }
        }
    }
    Err("no shell.qml found; set VEYRA_SHELL_DIR or keep it in ~/.config/quickshell".into())
}

/// Default entry point: replace this process with quickshell running this
/// checkout's QML. `exec` (not `spawn`) keeps signals, exit codes and the
/// compositor's process supervision exactly as if quickshell had been started
/// directly.
fn cmd_launch(daemonize: bool) -> Result<(), String> {
    let dir = shell_dir()?;
    let mut cmd = Command::new("quickshell");
    cmd.arg("-p")
        .arg(&dir)
        .arg("--log-rules")
        .arg(SHELL_LOG_RULES);
    // `qs -d` semantics: quickshell forks itself off the controlling terminal
    // after this exec, so the parent exits and the shell keeps running.
    if daemonize {
        cmd.arg("-d");
    }
    let err = cmd.exec();
    Err(format!("exec quickshell: {err}"))
}

fn print_help() {
    println!(
        "veyra — native backend for the quickshell shell

usage:
  veyra                 start the shell (quickshell -p <config dir>)
  veyra -d, --daemonize start detached in the background (qs -d)
  veyra --help          show this help

internal (spawned by the QML side):
  veyra ensure-daemon <pid>
  veyra daemon [pid]
  veyra ensure <nightlight|clipboard|kblayout> [pid]
  veyra wallpaper get|set <path>
  veyra nightlight daemon|ping|set <kelvin> [gamma]
  veyra clipboard daemon|ping
  veyra kblayout daemon|ping
  veyra settings get|set <json>
  veyra agents <status|hermes.list|hermes.delete|hermes.new|hermes.open|omp.list|omp.open|omp.new|omp.delete> [json]

env:
  VEYRA_SHELL_DIR       override the QML root the launcher starts"
    );
}

fn wallpaper_path() -> PathBuf {
    if let Ok(p) = env::var("VEYRA_WALLPAPER") {
        return PathBuf::from(p);
    }
    home().join(WALLPAPER_REL)
}

fn spawn_detached_daemon(pid: Option<u32>) -> Result<(), String> {
    // Detached spawn: double-fork + setsid so the daemon is reparented to
    // init, NOT a child of the shell. A QML `Process { running: true }`
    // daemon dies with every shell reload (both `qs` and `quickshell --reload`
    // tear down child processes), which was the alternating empty-state bug.
    //
    // It is still bound to the SHELL, not to the session: the pid is passed to
    // the daemon, which exits as soon as that process is gone.
    if let Some(pid) = pid {
        // This instance's runtime dir can only hold leftovers from a previous
        // daemon of the same pid (shell crash). Nothing is listening there or
        // the ping above would have returned Ok, so start clean.
        let _ = fs::remove_dir_all(instance_dir_for(Some(pid)));
    }
    let exe = env::current_exe().map_err(|e| format!("current_exe: {e}"))?;
    let mut cmd = Command::new(exe);
    cmd.arg("daemon");
    if let Some(pid) = pid {
        cmd.arg(pid.to_string());
        cmd.env("VEYRA_INSTANCE", pid.to_string());
    }
    cmd.stdin(std::process::Stdio::null());
    cmd.stdout(std::process::Stdio::null());
    cmd.stderr(std::process::Stdio::null());
    // SAFETY: pre_exec runs in the forked child before exec; setsid()+fork()
    // detach it into a new session so shell exit can never signal it.
    unsafe {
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
    spawn_detached_daemon(shell_pid())
}

fn ensure_all() -> Result<(), String> {
    // The normal boot path: the single daemon owns this session's sockets, so
    // spawn it (detached) when any of them is dead. A niri session has no
    // kblayout socket (hyprctl does not exist there); requiring it would
    // respawn a daemon on every shell start for a socket that can never come
    // up. nightlight exists on both compositors.
    prune_stale_instances();
    let alive = clipboard::ping().is_ok()
        && nightlight::ping().is_ok()
        && (is_niri() || kblayout::ping().is_ok());
    if alive {
        return Ok(());
    }
    spawn_detached_daemon(shell_pid())?;
    // Block until the daemon answers, so the shell can dial on the first try:
    // its socket clients only start once this process exits (Startup.daemonReady)
    // and a connect attempt before the bind is a ServerNotFoundError warning.
    wait_daemon()
}

/// Wait (bounded) until every socket of this session's daemon answers.
fn wait_daemon() -> Result<(), String> {
    let deadline = std::time::Instant::now() + Duration::from_millis(3000);
    loop {
        let up = control::ping().is_ok()
            && clipboard::ping().is_ok()
            && nightlight::ping().is_ok()
            && (is_niri() || kblayout::ping().is_ok());
        if up {
            return Ok(());
        }
        if std::time::Instant::now() > deadline {
            // Not fatal: the shell's clients keep retrying on their own.
            return Err("daemon did not answer within 3 s".into());
        }
        thread::sleep(Duration::from_millis(15));
    }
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
    let dir = instance_dir();
    fs::create_dir_all(&dir).map_err(|e| format!("mkdir {}: {e}", dir.display()))?;

    // One daemon per shell instance. Two concurrent `ensure-daemon` calls could
    // otherwise each win a different subsystem socket and both survive; the
    // flock makes the loser exit before starting any thread.
    match acquire_instance_lock(&dir) {
        Some(lock) => std::mem::forget(lock), // keep the fd (and the lock) open for life
        None => {
            eprintln!(
                "veyra daemon: {} already owned by a live daemon; exiting",
                dir.display()
            );
            return Ok(());
        }
    }

    // veyra cannot outlive its shell: the daemon is a child of nothing, so
    // poll the pid it was spawned for and take every thread down with us.
    if let Some(pid) = shell_pid() {
        thread::spawn(move || shell_watchdog(pid));
    }

    let mut workers: Vec<(&str, fn() -> Result<(), String>)> = vec![
        ("control", control::daemon),
        ("clipboard", clipboard::daemon),
        ("desktop", desktop::daemon),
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
                    "veyra daemon/{name}: not owner or loop ended; parking thread"
                ),
                Err(e) => eprintln!(
                    "veyra daemon/{name}: fatal: {e}; parking thread (other subsystems keep running)"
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
    fn flock(fd: i32, op: i32) -> i32;
}

const LOCK_EX: i32 = 2;
const LOCK_NB: i32 = 4;

fn acquire_instance_lock(dir: &Path) -> Option<File> {
    let path = dir.join("daemon.lock");
    let file = fs::OpenOptions::new()
        .create(true)
        .write(true)
        .open(&path)
        .ok()?;
    // SAFETY: valid fd, flock takes no pointers.
    let locked = unsafe { flock(file.as_raw_fd(), LOCK_EX | LOCK_NB) } == 0;
    if locked {
        Some(file)
    } else {
        None
    }
}

/// Exits the whole daemon (all subsystem threads) once the shell is gone.
fn shell_watchdog(pid: u32) {
    let proc = format!("/proc/{pid}");
    loop {
        thread::sleep(Duration::from_secs(1));
        if !Path::new(&proc).exists() {
            eprintln!("veyra daemon: shell pid {pid} is gone; exiting");
            std::process::exit(0);
        }
    }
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

/// Temp file + rename: readers never see a half-written file, and a crash
/// mid-write leaves the previous good file in place. Shared by every file this
/// daemon owns (settings.json, look state, niri's look files).
pub fn atomic_write(path: &Path, text: &str) -> Result<(), String> {
    let mut name = path.file_name().map(|n| n.to_os_string()).unwrap_or_default();
    name.push(".tmp");
    let tmp = path.with_file_name(name);
    fs::write(&tmp, text).map_err(|e| format!("write {}: {e}", tmp.display()))?;
    fs::rename(&tmp, path).map_err(|e| format!("rename {}: {e}", path.display()))
}

pub fn wallpaper_set(value: &str) -> Result<(), String> {
    let path = wallpaper_path();
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("mkdir {}: {e}", dir.display()))?;
    }
    fs::write(&path, value).map_err(|e| format!("write {}: {e}", path.display()))
}

fn main() {
    let mode = env::args().nth(1).unwrap_or_default();
    let result = match mode.as_str() {
        "" => cmd_launch(false),
        "-d" | "--daemonize" => cmd_launch(true),
        "-h" | "--help" => {
            print_help();
            Ok(())
        }
        "daemon" => {
            if let Some(pid) = parse_pid(env::args().nth(2)) {
                SHELL_PID.store(pid, Ordering::Relaxed);
            }
            cmd_daemon()
        }
        "ensure-daemon" => {
            let pid = parse_pid(env::args().nth(2));
            if let Some(pid) = pid {
                SHELL_PID.store(pid, Ordering::Relaxed);
            }
            ensure_all()
        }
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
        // Hand-checkable passthrough for the panel's backend: `veyra agents
        // status` prints the same JSON the shell receives over the socket.
        "agents" => match env::args().nth(2) {
            Some(op) => {
                let args = env::args().nth(3).unwrap_or_default();
                match agents::dispatch(&op, &args) {
                    Ok(v) => {
                        println!("{v}");
                        Ok(())
                    }
                    Err(e) => Err(e),
                }
            }
            None => Err("agents: missing op".into()),
        },
        // Hidden: measured numbers for a commit, never a build gate.
        "desktop-bench" => desktop::bench::run(env::args().nth(2)),
        "mime-bench" => mime::bench(),
        "ensure" => {
            let pid = parse_pid(env::args().nth(3));
            if let Some(pid) = pid {
                SHELL_PID.store(pid, Ordering::Relaxed);
            }
            match env::args().nth(2).as_deref() {
                Some(kind @ ("nightlight" | "clipboard" | "kblayout")) => ensure_daemon(kind),
                other => Err(format!("unknown ensure target {other:?} (nightlight|clipboard|kblayout)")),
            }
        }
        other => Err(format!(
            "unknown mode '{other}' (daemon|wallpaper|nightlight|clipboard|kblayout|settings|agents|ensure|ensure-daemon|desktop-bench|mime-bench)"
        )),
    };
    if let Err(e) = result {
        eprintln!("veyra: {e}");
        std::process::exit(1);
    }
}

