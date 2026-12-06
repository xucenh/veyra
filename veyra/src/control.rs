//! Control socket: ONE bidirectional line protocol between the shell and this
//! daemon.
//!
//! Replaces the old push path (`qs ipc call`, which forked the whole `qs`
//! binary per message — ~22 ms — after a 1 s mtime poll) and the separate
//! settings-watch thread. The shell connects once and keeps the connection;
//! commands go down the same socket the daemon pushes events on, the same
//! shape `veyra-clipboard.sock` already uses.
//!
//! Wire format, one line per message, `op\tpayload`:
//!   shell -> daemon   `ping` | `settings.set\t<json>` | `wallpaper.set\t<path>`
//!                     `call\t<id>\tstore.<op>\t<json>` (reply `ret`)
//!                     `call\t<id>\twallpapers.scan` (async, see `serve`)
//!   daemon -> shell   `ok` | `pong` | `err\t<msg>` | `state\t<json>`
//!                     `colors\t<json>` | `ret\t<id>\t<json>`
//!
//! State lives in QML; the daemon owns the FILES (it is the only writer and the
//! only watcher of `settings.json` and `matugen.colors`). `state` is an
//! EXTERNAL settings change — a hand edit or a one-shot `veyra settings
//! set` — pushed from `watch::file_changed`, i.e. on the inotify event, never
//! on a timer. The daemon's own writes are deduped against `last_written`, so
//! the shell never receives an echo of a write it just made — that echo is what
//! the old `pushGuardMs` timer existed to drop.

use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread;
use std::time::Duration;

use crate::settings;

pub fn sock_path() -> PathBuf {
    if let Ok(p) = std::env::var("VEYRA_CONTROL_SOCK") {
        return PathBuf::from(p);
    }
    crate::instance_dir().join("veyra-control.sock")
}

/// True when a daemon is answering on this shell's control socket.
pub fn ping() -> Result<(), String> {
    let path = sock_path();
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
    let n = stream.read(&mut buf).map_err(|e| format!("read: {e}"))?;
    match std::str::from_utf8(&buf[..n]).unwrap_or("") {
        s if s.contains("pong") => Ok(()),
        _ => Err("unexpected ping reply".into()),
    }
}

/// Connected shell clients + the last settings text this daemon wrote.
struct Hub {
    clients: Mutex<Vec<UnixStream>>,
    last_written: Mutex<Option<String>>,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    // A panicking client thread must not take the whole daemon down.
    m.lock().unwrap_or_else(|e| e.into_inner())
}

impl Hub {
    fn push(&self, line: &str) {
        let mut list = lock(&self.clients);
        let mut dead = Vec::new();
        for (i, client) in list.iter_mut().enumerate() {
            if client
                .write_all(line.as_bytes())
                .and_then(|_| client.write_all(b"\n"))
                .and_then(|_| client.flush())
                .is_err()
            {
                dead.push(i);
            }
        }
        for i in dead.into_iter().rev() {
            list.remove(i);
        }
    }
}

fn handle(line: &str, hub: &Hub) -> String {
    let (op, payload) = line.split_once('\t').unwrap_or((line, ""));
    match op {
        "ping" => "pong".into(),
        "settings.set" => {
            // Record the text BEFORE the write: the inotify event can land
            // while `write` is still returning, and an unrecorded write would
            // be broadcast back at its own author.
            let text = payload.trim().to_string();
            let prev = lock(&hub.last_written).replace(text.clone());
            match settings::write(&text) {
                Ok(()) => "ok".into(),
                Err(e) => {
                    *lock(&hub.last_written) = prev;
                    format!("err\t{e}")
                }
            }
        }
        "wallpaper.set" => match crate::wallpaper_set(payload.trim()) {
            Ok(()) => "ok".into(),
            Err(e) => format!("err\t{e}"),
        },
        // Store ops always answer JSON so a caller can tell a result from an
        // error without parsing a second prefix. `store.` is the namespace on
        // the wire; the store itself only knows the bare op names (`Store.qml`
        // adds the prefix, so the shell cannot call a non-store handler here).
        op if op.starts_with("store.") => match crate::store::dispatch(&op["store.".len()..], payload) {
            Ok(v) => v,
            Err(e) => serde_json::json!({ "error": e }).to_string(),
        },
        // The MIME index and the `mimeapps.list` writes ride the same
        // request/response client (`Store.rpc`) but do their own work on this
        // connection's thread: the index reads ~1100 files and must never sit
        // on the store's writer thread.
        op if op.starts_with("mime.") => match crate::mime::dispatch(&op["mime.".len()..], payload) {
            Ok(v) => v,
            Err(e) => serde_json::json!({ "error": e }).to_string(),
        },
        // File writers this daemon owns: niri's look files and the shell's
        // one-shot state files. Both used to be `sh -c printf` forks from QML.
        op if op.starts_with("look.") || op.starts_with("state.") => {
            match crate::look::dispatch(op, payload) {
                Ok(v) => v,
                Err(e) => serde_json::json!({ "error": e }).to_string(),
            }
        }
        // kitty's generated config + the SIGUSR1 reload. Same request/response
        // client, own files (the niri writer must never grow terminal code).
        op if op.starts_with("kitty.") => match crate::kitty::dispatch(&op["kitty.".len()..], payload) {
            Ok(v) => v,
            Err(e) => serde_json::json!({ "error": e }).to_string(),
        },
        // Agent session stores and terminal launches. Answered on this thread
        // like `mime.`/`desktop.`: reading a capped session list is a few ms,
        // and the store's writer thread must never wait for a fork.
        op if op.starts_with("agents.") => {
            match crate::agents::dispatch(&op["agents.".len()..], payload) {
                Ok(v) => v,
                Err(e) => serde_json::json!({ "error": e }).to_string(),
            }
        }
        // Desktop metadata: answered on this thread like `mime.` — a warm
        // query is microseconds and a cold scan is ~10 ms, once. The watcher's
        // rebuild runs on the desktop worker thread, so a filesystem rescan can
        // never sit on this connection. Every reply is JSON with an `error`
        // field, never `err\t`.
        op if op.starts_with("desktop.") => {
            match crate::desktop::dispatch(&op["desktop.".len()..], payload) {
                Ok(v) => v,
                Err(e) => serde_json::json!({ "error": e }).to_string(),
            }
        }
        // dwl tag switching (its config.h datagram socket): a pill click turns
        // into one `view` command; the resulting state arrives as a `dwl\t`
        // push from the watcher below.
        op if op.starts_with("dwl.") => match crate::dwl::dispatch(&op["dwl.".len()..], payload) {
            Ok(v) => v,
            Err(e) => serde_json::json!({ "error": e }).to_string(),
        },
        // `wallpapers.cancel` (the picker closing). `scan` is answered on its
        // own thread by `serve` — it forks ImageMagick per file and must never
        // block the connection that also carries `wallpaper.set`.
        op if op.starts_with("wallpapers.") => {
            match crate::wallpapers::dispatch(&op["wallpapers.".len()..], payload) {
                Ok(v) => v,
                Err(e) => serde_json::json!({ "error": e }).to_string(),
            }
        }
        other => format!("err\tunknown op {other:?}"),
    }
}

/// External-edit watch: an inotify event on the settings DIRECTORY, never a
/// poll. Any change that is not the text this daemon last wrote is broadcast to
/// every client.
fn watch(hub: Arc<Hub>) {
    settings::watch(move |text| {
        {
            let mut last = lock(&hub.last_written);
            if last.as_deref() == Some(text) {
                return;
            }
            *last = Some(text.to_string());
        }
        hub.push(&format!("state\t{text}"));
    });
}

/// Colors: `colors.rs` owns the inotify watch, path and parse; this owns the
/// wire. A push happens on the kernel event, never on a timer.
fn colors_watch(hub: Arc<Hub>) {
    crate::colors::watch(|json| hub.push(&format!("colors\t{json}")));
}

fn serve(stream: UnixStream, hub: Arc<Hub>) {
    let Ok(mut writer) = stream.try_clone() else {
        return;
    };
    let push_clone = match stream.try_clone() {
        Ok(c) => c,
        Err(_) => return,
    };
    // Identity for the deregister below: the fd is unique among live clients.
    let reg_fd = push_clone.as_raw_fd();
    lock(&hub.clients).push(push_clone);
    // A shell that connected after the last matugen run (or before the daemon
    // existed) gets the current palette immediately instead of waiting for the
    // next change.
    if let Some(colors) = crate::colors::read_json() {
        let _ = writer.write_all(format!("colors\t{colors}\n").as_bytes());
        let _ = writer.flush();
    }
    // Cached dwl tag snapshot: a shell connecting after the compositor's last
    // update renders the current tags immediately. `Dwl.qml` also asks for
    // `dwl.status` on connect, which covers the tiny window before the first
    // subscribe round-trip has filled this cache.
    if let Some(json) = crate::dwl::read_json() {
        let _ = writer.write_all(format!("dwl\t{json}\n").as_bytes());
        let _ = writer.flush();
    }
    // Shared because a long op (a wallpaper scan) answers from its own thread;
    // `ret\t<id>` is already how the shell matches replies, so a late one is
    // legal and several ops may be in flight.
    let writer = Arc::new(Mutex::new(writer));
    let reader = BufReader::new(stream);
    for line in reader.lines() {
        let Ok(line) = line else { break };
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        // `call\t<id>\t<op>\t<args>` = request/response: the reply carries the
        // caller's id so one shell socket can have several ops in flight.
        let reply = match line.strip_prefix("call\t") {
            Some(rest) => {
                let (id, cmd) = rest.split_once('\t').unwrap_or((rest, ""));
                let (op, args) = cmd.split_once('\t').unwrap_or((cmd, ""));
                // A wallpaper scan forks ImageMagick per file and waits for the
                // whole folder; a mullvad op forks the CLI and may wait for the
                // network (`relay update`) or for a click (`pick-window`). Both
                // run off this thread so `wallpaper.set` / `settings.set` on the
                // same socket are never queued behind them, and both answer
                // whenever they finish.
                let job: Option<Box<dyn FnOnce() -> String + Send>> = if op == "wallpapers.scan" {
                    let args = args.to_string();
                    Some(Box::new(move || {
                        crate::wallpapers::dispatch("scan", &args)
                            .unwrap_or_else(|e| serde_json::json!({ "error": e }).to_string())
                    }))
                } else if let Some(sub) = op.strip_prefix("mullvad.") {
                    let args = args.to_string();
                    let sub = sub.to_string();
                    Some(Box::new(move || {
                        crate::mullvad::dispatch(&sub, &args)
                            .unwrap_or_else(|e| serde_json::json!({ "error": e }).to_string())
                    }))
                } else {
                    None
                };
                if let Some(job) = job {
                    let out = writer.clone();
                    let id = id.to_string();
                    thread::spawn(move || {
                        let body = job();
                        let mut w = lock(&out);
                        let _ = w
                            .write_all(format!("ret\t{id}\t{body}").as_bytes())
                            .and_then(|_| w.write_all(b"\n"))
                            .and_then(|_| w.flush());
                    });
                    continue;
                }
                format!("ret\t{id}\t{}", handle(cmd, &hub))
            }
            None => handle(line, &hub),
        };
        let mut w = lock(&writer);
        if w.write_all(reply.as_bytes())
            .and_then(|_| w.write_all(b"\n"))
            .and_then(|_| w.flush())
            .is_err()
        {
            break;
        }
    }
    // Deregister BEFORE the streams drop: otherwise every dead connection sits
    // in `clients` (one leaked fd each, ~200 after an afternoon of restarts)
    // until the next push happens to prune it.
    lock(&hub.clients).retain(|c| c.as_raw_fd() != reg_fd);
}

/// Binds the control socket and serves every shell that connects. Runs as its
/// own daemon thread; a bind failure parks this subsystem like the others.
pub fn daemon() -> Result<(), String> {
    let path = sock_path();
    // Leftover from a previous daemon of this same shell (crash): nothing is
    // listening or this thread would not be starting.
    let _ = fs::remove_file(&path);
    let listener =
        UnixListener::bind(&path).map_err(|e| format!("bind {}: {e}", path.display()))?;

    // Seed the dedupe with what is on disk NOW: the first watcher tick must
    // not look like an external edit and echo the file back at the shell.
    let hub = Arc::new(Hub {
        clients: Mutex::new(Vec::new()),
        last_written: Mutex::new(settings::read().ok()),
    });
    {
        let hub = hub.clone();
        thread::spawn(move || watch(hub));
    }
    {
        let hub = hub.clone();
        thread::spawn(move || colors_watch(hub));
    }
    // Only dwl has the config.h datagram socket; on niri/Hyprland the thread
    // would retry a path that can never appear. Tests run this daemon too, so
    // keep them off the live compositor socket.
    #[cfg(not(test))]
    if crate::dwl::active() {
        let hub = hub.clone();
        thread::spawn(move || crate::dwl::watch(move |line| hub.push(line)));
    }
    {
        // Store events (`store\t<kind>\t<json>`) ride the same connection: a
        // debounced write flushes after the shell asked, so its result can only
        // be a push.
        let hub = hub.clone();
        crate::store::set_push(move |line| hub.push(line));
    }
    // Same for the Mullvad adapter: state + relay model pushes on the socket the
    // shell already holds.
    {
        let hub = hub.clone();
        crate::mullvad::set_push(Box::new(move |line| hub.push(line)));
    }
    for stream in listener.incoming() {
        let Ok(stream) = stream else { continue };
        let hub = hub.clone();
        thread::spawn(move || serve(stream, hub));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn socket_roundtrip_refuses_garbage_and_dedupes() {
        let _guard = crate::store::TEST_LOCK
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("veyra-ctl-{}", std::process::id()));
        let _ = fs::create_dir_all(&dir);
        let sock = dir.join("control.sock");
        std::env::set_var("VEYRA_SETTINGS", dir.join("settings.json"));
        std::env::set_var("VEYRA_DB_DIR", dir.join("db"));
        std::env::set_var("VEYRA_CONTROL_SOCK", &sock);
        // The daemon is matugen.colors' only watcher, so it pushes the palette
        // to every client the moment it connects.
        std::env::set_var("VEYRA_COLORS", dir.join("matugen.colors"));
        fs::write(dir.join("matugen.colors"), "primary: #112233\n").unwrap();

        thread::spawn(|| {
            let _ = daemon();
        });

        let mut stream = None;
        for _ in 0..100 {
            thread::sleep(Duration::from_millis(20));
            if let Ok(s) = UnixStream::connect(&sock) {
                stream = Some(s);
                break;
            }
        }
        let stream = stream.expect("control socket never appeared");
        let mut reader = BufReader::new(stream.try_clone().unwrap());
        let mut writer = stream;
        reader
            .get_ref()
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        // Connect-time palette push, before any reply: a shell that missed the
        // boot read (or started before this daemon) is still correct.
        let mut first = String::new();
        reader.read_line(&mut first).unwrap();
        assert_eq!(first.trim_end(), "colors\t{\"primary\":\"#112233\"}");

        let mut ask = |line: &str| {
            writer.write_all(format!("{line}\n").as_bytes()).unwrap();
            writer.flush().unwrap();
            let mut reply = String::new();
            reader.read_line(&mut reply).unwrap();
            reply.trim_end().to_string()
        };

        assert_eq!(ask("ping"), "pong");
        assert_eq!(ask("settings.set\t{\"barHeight\":40}"), "ok");
        assert_eq!(settings::read().unwrap(), "{\"barHeight\":40}");

        // Junk is refused, the previous good file survives.
        assert!(ask("settings.set\tnope").starts_with("err\t"));
        assert_eq!(settings::read().unwrap(), "{\"barHeight\":40}");

        // Store ops ride the same socket inside the `call` envelope: the reply
        // carries the caller's id and a JSON body (this is what Store.qml
        // writes, so the shell cannot drift from the daemon).
        assert_eq!(
            ask("call\t7\tstore.launcher.usage\t{}"),
            "ret\t7\t{\"counts\":{},\"last\":{}}"
        );
        assert!(ask("call\t8\tstore.bogus\t{}").starts_with("ret\t8\t{\"error\""));

        // kitty's generated config rides the same `call` envelope. The op is
        // namespaced on the wire (`kitty.push`) while the module sees the bare
        // name; a mismatch between those two silently disabled the whole
        // transparency sync, so this asserts through the socket, not through
        // `kitty::dispatch`.
        let kitty_dir = dir.join("kitty");
        fs::create_dir_all(&kitty_dir).unwrap();
        fs::write(kitty_dir.join("kitty.conf"), "font_size 12\n").unwrap();
        std::env::set_var("VEYRA_KITTY_DIR", &kitty_dir);
        std::env::set_var("VEYRA_KITTY_RELOAD", "0");
        let reply = ask("call\t9\tkitty.push\t{\"opacity\":0.55}");
        assert!(reply.contains("\"reload\":\"skipped\""), "{reply}");
        assert!(fs::read_to_string(kitty_dir.join("quickshell.conf"))
            .unwrap()
            .contains("background_opacity 0.55"));
        drop(ask);

        // A hand edit is pushed from the inotify watch (not a timer), and the
        // daemon's own write above is never echoed back.
        fs::write(dir.join("settings.json"), "{\"barHeight\":44}").unwrap();
        let mut pushed = String::new();
        reader.read_line(&mut pushed).unwrap();
        assert_eq!(pushed.trim_end(), "state\t{\"barHeight\":44}");

        // The WATCH is what makes a matugen run visible (the connect push only
        // covers a shell that missed boot): rewrite the file, expect a push.
        fs::write(dir.join("matugen.colors"), "primary: #445566\n").unwrap();
        let mut pushed = String::new();
        reader.read_line(&mut pushed).unwrap();
        assert_eq!(pushed.trim_end(), "colors\t{\"primary\":\"#445566\"}");

        let _ = fs::remove_dir_all(&dir);
    }
}
