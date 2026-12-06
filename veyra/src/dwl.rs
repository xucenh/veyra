//! dwl tag state and tag switching.
//!
//! dwl has no IPC, so the compositor side lives in its `config.h` (dwl.c is
//! untouched): every `printstatus()` line is mirrored as one SOCK_DGRAM
//! datagram to the last peer that subscribed, and the same socket accepts
//! `view <output> <tag>`. This module is that peer:
//!
//!   * a watcher thread binds `$XDG_RUNTIME_DIR/veyra-<pid>/dwl.sock`, sends
//!     `sub` to `$XDG_RUNTIME_DIR/dwl-ctl.sock` (every 2 s while quiet, so a
//!     restarted compositor is picked up), parses tag lines and pushes one
//!     `dwl\t<json>` snapshot over the shell's control socket;
//!   * `dwl.view` (sent by `Dwl.qml` through `Store.rpc`) turns a pill click
//!     into a datagram handled on dwl's event loop.
//!
//! The latest snapshot is cached because a shell that connects after the
//! compositor's last status update must still render the current tags on its
//! first frame.

use std::collections::BTreeMap;
use std::env;
use std::fs;
use std::os::unix::net::UnixDatagram;
use std::path::PathBuf;
use std::sync::{LazyLock, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const DEFAULT_TAGS: u32 = 9;
/// Retry interval while the compositor socket is not up yet.
#[cfg_attr(test, allow(dead_code))]
const SUB_RETRY: Duration = Duration::from_millis(500);
/// Bounded blocking read; also the idle tick for the subscribe retry.
const READ_TIMEOUT: Duration = Duration::from_millis(250);

/// Same detection as `services/Session.qml`: only dwl cannot use any
/// compositor IPC module, so everything here is gated on it.
pub fn active() -> bool {
    let names = format!(
        "{}:{}",
        env::var("XDG_CURRENT_DESKTOP").unwrap_or_default(),
        env::var("XDG_SESSION_DESKTOP").unwrap_or_default()
    )
    .to_lowercase();
    names.split(':').any(|n| n.trim() == "dwl")
}

/// The compositor's datagram socket (see dwl `config.h`).
pub fn sock_path() -> PathBuf {
    if let Ok(p) = env::var("VEYRA_DWL_SOCK") {
        return PathBuf::from(p);
    }
    PathBuf::from(env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into()))
        .join("dwl-ctl.sock")
}

#[derive(Clone, Copy, Default, PartialEq)]
struct Tags {
    selmon: bool,
    occ: u32,
    sel: u32,
    urg: u32,
}

static CACHE: LazyLock<Mutex<Option<String>>> = LazyLock::new(|| Mutex::new(None));

/// Last pushed snapshot, for connect-time catch-up in `control::serve`.
pub fn read_json() -> Option<String> {
    CACHE.lock().ok().and_then(|g| g.clone())
}

/// `dwl.status` reply: the cached snapshot, waiting briefly for the watcher's
/// first subscribe round-trip. The shell can connect a few ms before that
/// lands; without the wait its first frame would have an empty tag strip
/// until the next compositor event. The wait runs on the caller's connection
/// thread, never on the shared event path.
pub fn read_json_wait(timeout: Duration) -> Option<String> {
    let deadline = Instant::now() + timeout;
    loop {
        if let Some(json) = read_json() {
            return Some(json);
        }
        if Instant::now() >= deadline {
            return None;
        }
        thread::sleep(Duration::from_millis(10));
    }
}

#[cfg_attr(test, allow(dead_code))]
fn set_json(json: &str) {
    if let Ok(mut slot) = CACHE.lock() {
        *slot = Some(json.to_string());
    }
}

/// Parse the datagrams dwl mirrors from `printstatus()`. Only the fields the
/// bar renders are kept; titles/appids/layout are ignored. A datagram holds
/// exactly one `printf` line, but a window title may itself contain newlines,
/// so every line is inspected separately.
fn apply(state: &mut BTreeMap<String, Tags>, tag_count: &mut u32, datagram: &[u8]) -> bool {
    let Ok(text) = std::str::from_utf8(datagram) else {
        return false;
    };
    let mut changed = false;
    for line in text.lines() {
        let mut parts = line.split_whitespace();
        let Some(name) = parts.next() else { continue };
        let Some(key) = parts.next() else { continue };
        if name == "tagcount" {
            if let Ok(n) = key.parse::<u32>() {
                if n > 0 && *tag_count != n {
                    *tag_count = n;
                    changed = true;
                }
            }
            continue;
        }
        let next_u32 = |parts: &mut std::str::SplitWhitespace| {
            parts.next().and_then(|v| v.parse::<u32>().ok()).unwrap_or(0)
        };
        let mon = state.entry(name.to_string()).or_default();
        match key {
            // `<output> tags <occupied> <selected> <selected client> <urgent>`
            "tags" => {
                let occ = next_u32(&mut parts);
                let sel = next_u32(&mut parts);
                let _selclient = next_u32(&mut parts);
                let urg = next_u32(&mut parts);
                if (mon.occ, mon.sel, mon.urg) != (occ, sel, urg) {
                    *mon = Tags {
                        occ,
                        sel,
                        urg,
                        ..*mon
                    };
                    changed = true;
                }
            }
            "selmon" => {
                let selmon = parts.next() == Some("1");
                if mon.selmon != selmon {
                    mon.selmon = selmon;
                    changed = true;
                }
            }
            _ => {}
        }
    }
    changed
}

fn encode(state: &BTreeMap<String, Tags>, tag_count: u32) -> String {
    let mut monitors = serde_json::Map::new();
    for (name, m) in state {
        monitors.insert(
            name.clone(),
            serde_json::json!({
                "occ": m.occ,
                "sel": m.sel,
                "urg": m.urg,
                "selmon": m.selmon,
            }),
        );
    }
    serde_json::json!({ "tagCount": tag_count, "monitors": monitors }).to_string()
}

/// Bind the client end, subscribe to dwl, and push every change. Runs for the
/// daemon's lifetime in its own thread (like the colors watcher).
#[cfg_attr(test, allow(dead_code))]
pub fn watch(push: impl Fn(&str) + Send + 'static) {
    let client_path = crate::instance_dir().join("dwl.sock");
    watch_at(sock_path(), client_path, push);
}

fn watch_at(path: PathBuf, client_path: PathBuf, push: impl Fn(&str) + Send + 'static) {
    // A previous daemon of this shell may have died without unlinking.
    let _ = fs::remove_file(&client_path);
    let sock = match UnixDatagram::bind(&client_path) {
        Ok(sock) => sock,
        Err(e) => {
            eprintln!("veyra dwl: bind {}: {e}; parking", client_path.display());
            return;
        }
    };
    let _ = sock.set_read_timeout(Some(READ_TIMEOUT));

    let mut state: BTreeMap<String, Tags> = BTreeMap::new();
    let mut tag_count = DEFAULT_TAGS;
    let mut buf = [0u8; 8192];
    // One subscription is enough: the compositor mirrors every later
    // printstatus() to us. Retry only until the socket accepts it.
    let mut subscribed = false;
    let mut last_try = Instant::now() - SUB_RETRY;

    loop {
        if !subscribed && last_try.elapsed() >= SUB_RETRY {
            subscribed = sock.send_to(b"sub", &path).is_ok();
            last_try = Instant::now();
        }
        match sock.recv(&mut buf) {
            Ok(n) => {
                let mut changed = apply(&mut state, &mut tag_count, &buf[..n]);
                // Drain whatever else printstatus mirrored in the same tick so
                // one push carries the whole update (and never a torn state).
                let _ = sock.set_nonblocking(true);
                while let Ok(n) = sock.recv(&mut buf) {
                    changed |= apply(&mut state, &mut tag_count, &buf[..n]);
                }
                let _ = sock.set_nonblocking(false);
                if changed {
                    let json = encode(&state, tag_count);
                    set_json(&json);
                    push(&format!("dwl\t{json}"));
                }
            }
            Err(e) => match e.kind() {
                std::io::ErrorKind::WouldBlock
                | std::io::ErrorKind::TimedOut
                | std::io::ErrorKind::Interrupted => {}
                _ => thread::sleep(READ_TIMEOUT),
            },
        }
    }
}

/// `dwl.view`: `{output, tag}` -> `view <output> <tag>` datagram. Handled by
/// the compositor; the reply only reports that the command was sent, the
/// resulting state arrives through the watcher.
pub fn dispatch(op: &str, payload: &str) -> Result<String, String> {
    match op {
        // Snapshot for a freshly connected shell (see read_json_wait).
        "status" => {
            if !active() {
                return Err("not a dwl session".into());
            }
            // No compositor socket = the installed dwl predates the config.h
            // channel; answer immediately instead of waiting for data that
            // cannot arrive.
            if !sock_path().exists() {
                return Ok(
                    serde_json::json!({ "tagCount": DEFAULT_TAGS, "monitors": {} }).to_string(),
                );
            }
            Ok(read_json_wait(Duration::from_millis(500)).unwrap_or_else(|| {
                serde_json::json!({ "tagCount": DEFAULT_TAGS, "monitors": {} }).to_string()
            }))
        }
        "view" => {
            if !active() {
                return Err("not a dwl session".into());
            }
            let args: serde_json::Value =
                serde_json::from_str(payload).map_err(|e| format!("bad args: {e}"))?;
            let output = args.get("output").and_then(|v| v.as_str()).unwrap_or("");
            let tag = args
                .get("tag")
                .and_then(|v| v.as_u64())
                .ok_or("missing tag")?;
            // dwl's TAGCOUNT is 31 max; 1-based. The compositor re-checks.
            if tag == 0 || tag > 31 {
                return Err("tag out of range".into());
            }
            if output.chars().any(char::is_whitespace) {
                return Err("bad output name".into());
            }
            let line = if output.is_empty() {
                format!("view {tag}")
            } else {
                format!("view {output} {tag}")
            };
            let sock = UnixDatagram::unbound().map_err(|e| format!("socket: {e}"))?;
            sock.send_to(line.as_bytes(), sock_path())
                .map_err(|e| format!("send: {e}"))?;
            Ok("{\"ok\":true}".into())
        }
        other => Err(format!("unknown dwl op {other:?}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn status_datagrams_become_one_snapshot() {
        let mut state = BTreeMap::new();
        let mut count = DEFAULT_TAGS;
        assert!(apply(&mut state, &mut count, b"tagcount 5"));
        assert_eq!(count, 5);
        assert!(apply(&mut state, &mut count, b"eDP-1 tags 511 1 0 16"));
        assert!(apply(&mut state, &mut count, b"eDP-1 selmon 1"));
        // Repeated identical status is a no-op (no push storm).
        assert!(!apply(&mut state, &mut count, b"eDP-1 tags 511 1 0 16"));
        let m = state.get("eDP-1").expect("monitor row");
        assert_eq!((m.occ, m.sel, m.urg, m.selmon), (511, 1, 16, true));
        let json = encode(&state, count);
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        assert_eq!(v["tagCount"], 5);
        assert_eq!(v["monitors"]["eDP-1"]["selmon"], true);
        assert_eq!(v["monitors"]["eDP-1"]["urg"], 16);
    }

    #[test]
    fn multi_line_title_does_not_break_following_fields() {
        let mut state = BTreeMap::new();
        let mut count = DEFAULT_TAGS;
        // One printf line whose title contains a newline.
        apply(&mut state, &mut count, b"HDMI-A-1 title first\nsecond");
        apply(&mut state, &mut count, b"HDMI-A-1 tags 1 2 0 4");
        let m = state.get("HDMI-A-1").expect("monitor row");
        assert_eq!((m.occ, m.sel, m.urg), (1, 2, 4));
    }
    #[test]
    fn watcher_subscribes_and_pushes_snapshot() {
        let dir = std::env::temp_dir().join(format!(
            "veyra-dwl-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        let dwl_path = dir.join("dwl.sock");
        let client_path = dir.join("client.sock");
        let server = UnixDatagram::bind(&dwl_path).unwrap();
        let (tx, rx) = std::sync::mpsc::channel::<String>();
        {
            let dwl_path = dwl_path.clone();
            thread::spawn(move || {
                watch_at(dwl_path, client_path, move |line| {
                    let _ = tx.send(line.to_string());
                });
            });
        }
        server
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();
        let mut buf = [0u8; 64];
        let (n, peer) = server.recv_from(&mut buf).expect("subscription");
        assert_eq!(&buf[..n], b"sub");
        let peer = peer.as_pathname().expect("bound client path").to_path_buf();
        for line in ["tagcount 9\n", "eDP-1 tags 3 1 0 2\n", "eDP-1 selmon 1\n"] {
            server.send_to(line.as_bytes(), &peer).unwrap();
        }
        let mut got = String::new();
        for _ in 0..10 {
            let line = rx.recv_timeout(Duration::from_secs(2)).expect("state push");
            if line.contains("\"selmon\":true") && line.contains("\"urg\":2") {
                got = line;
                break;
            }
        }
        assert!(got.starts_with("dwl\t"), "{got:?}");
        let v: serde_json::Value = serde_json::from_str(&got[4..]).unwrap();
        assert_eq!(v["tagCount"], 9);
        assert_eq!(v["monitors"]["eDP-1"]["sel"], 1);
        assert_eq!(v["monitors"]["eDP-1"]["occ"], 3);
        assert_eq!(v["monitors"]["eDP-1"]["urg"], 2);
        let _ = fs::remove_dir_all(&dir);
    }
}

