//! Mullvad adapter: the CLI invocations, their parsers, the per-relay feature
//! sets and the status poll, in ONE place.
//!
//! It used to be twelve `Process` objects in `services/Mullvad.qml` plus ~300
//! lines of text scraping in JS: a 723-line indented relay tree, a comma-token
//! location line, `/proc/<pid>/comm` names read by a `sh` while-read loop, and
//! the 1 MB `/var/cache/mullvad-vpn/relays.json` `cat`-ed and `JSON.parse`-d in
//! QML to build three hostname sets and filter the tree per render.
//!
//! Now the shell only renders. Every op answers on its own thread (see
//! `control::serve`) and the daemon pushes the result:
//!   `store\tmullvad\t<json>`        tunnel state, constraints, split-tunnel list
//!   `store\tmullvadRelays\t<json>`  relay tree + the tree filtered for `mode`
//! Relays are pushed only when the tree, the mode or the feature cache changes;
//! the 1.5 s poll only pushes when the small state actually differs.
//!
//! Nothing runs at boot: `probe` (one PATH lookup, then the first reads) is sent
//! at `Startup.warm`, `start` opens the poll and `stop` closes it, so a closed
//! panel costs no forks at all.

use serde_json::{json, Value};
use std::collections::HashSet;
use std::env;
use std::fs;
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, MutexGuard};
use std::thread;
use std::time::Duration;

const POLL_MS: u64 = 1500;
const RELAY_CACHE: &str = "/var/cache/mullvad-vpn/relays.json";

#[derive(Clone, Default)]
struct City {
    code: String,
    name: String,
    hosts: Vec<String>,
}

#[derive(Clone, Default)]
struct Country {
    code: String,
    name: String,
    cities: Vec<City>,
}

#[derive(Default)]
struct Inner {
    checked: bool,
    available: bool,
    daemon_up: bool,
    state: String,
    relay: String,
    visible: String,
    country: String,
    city: String,
    host: String,
    mode: String,
    excluded: Vec<(u32, String)>,
    relays: Vec<Country>,
    relays_loaded: bool,
    relays_busy: bool,
    features_loaded: bool,
    lwo: HashSet<String>,
    quic: HashSet<String>,
    ss: HashSet<String>,
    picking: bool,
    notice: String,
    error: String,
    // Last pushed state line: the poll runs every 1.5 s and must not spam the
    // shell with an identical snapshot.
    last_state: String,
}

static INNER: Mutex<Option<Inner>> = Mutex::new(None);
static PUSH: Mutex<Option<Box<dyn Fn(&str) + Send + Sync>>> = Mutex::new(None);
/// The network panel is open: the poll thread may run.
static ACTIVE: AtomicBool = AtomicBool::new(false);
/// A poll thread is alive (it exits on its own when `ACTIVE` goes false).
static POLLING: AtomicBool = AtomicBool::new(false);
/// One CLI conversation at a time, so a `set` cannot race the poll.
static OP_LOCK: Mutex<()> = Mutex::new(());

pub fn set_push(f: Box<dyn Fn(&str) + Send + Sync>) {
    *lock(&PUSH) = Some(f);
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn with<T>(f: impl FnOnce(&mut Inner) -> T) -> T {
    let mut guard = lock(&INNER);
    f(guard.get_or_insert_with(Inner::default))
}

fn op_guard() -> MutexGuard<'static, ()> {
    lock(&OP_LOCK)
}

fn push(line: String) {
    if let Some(f) = lock(&PUSH).as_ref() {
        f(&line);
    }
}

fn push_state() {
    let text = with(|i| state_json(i));
    let changed = with(|i| {
        if i.last_state == text {
            false
        } else {
            i.last_state = text.clone();
            true
        }
    });
    if changed {
        push(format!("store\tmullvad\t{text}"));
    }
}

fn push_relays() {
    push(format!("store\tmullvadRelays\t{}", with(|i| relays_json(i))));
}

// ── parsing ───────────────────────────────────────────────────────────────

fn field<'a>(lines: impl Iterator<Item = &'a str>, name: &str) -> String {
    for line in lines {
        let Some(i) = line.find(':') else { continue };
        if line[..i].trim() == name {
            return line[i + 1..].trim().to_string();
        }
    }
    String::new()
}

/// First non-empty line is the state word (`Connected`, `Blocked: …`, …).
fn parse_status(text: &str) -> (String, String, String) {
    let head = text
        .lines()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())
        .unwrap_or("")
        .to_ascii_lowercase();
    let state = if head.starts_with("connected") {
        "connected"
    } else if head.starts_with("connecting") {
        "connecting"
    } else if head.starts_with("disconnecting") {
        "disconnecting"
    } else if head.starts_with("disconnected") {
        "disconnected"
    } else if head.starts_with("blocked") {
        "blocked"
    } else if head.starts_with("error") {
        "error"
    } else {
        "unknown"
    };
    let relay = field(text.lines(), "Relay");
    let visible = field(text.lines(), "Visible location");
    (state.to_string(), relay, visible)
}

/// "Location: city hel, fi, hostname fi-hel-wg-101" — comma separated, the
/// country is a BARE two-letter token (`country se` for a country-only
/// constraint), `any` clears it.
fn parse_constraints(text: &str) -> (String, String, String) {
    let line = field(text.lines(), "Location");
    if line.is_empty() || line == "any" {
        return (String::new(), String::new(), String::new());
    }
    let (mut cc, mut ci, mut host) = (String::new(), String::new(), String::new());
    for part in line.split(',') {
        let t = part.trim();
        let bare = |n: usize| t.len() == n && t.bytes().all(|b| b.is_ascii_lowercase());
        if let Some(v) = t.strip_prefix("country ") {
            cc = v.trim().to_string();
        } else if let Some(v) = t.strip_prefix("city ") {
            ci = v.trim().to_string();
        } else if let Some(v) = t.strip_prefix("hostname ") {
            host = v.trim().to_string();
        } else if bare(2) {
            cc = t.to_string();
        } else if bare(3) {
            ci = t.to_string();
        } else if !t.is_empty() && t != "any" {
            host = t.to_string();
        }
    }
    (cc, ci, host)
}

fn parse_mode(text: &str) -> String {
    let line = text
        .lines()
        .find(|l| l.trim_start().starts_with("mode:"))
        .unwrap_or("");
    line.split(':')
        .nth(1)
        .map(|v| {
            v.trim()
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric() || *c == '-')
                .collect::<String>()
        })
        .unwrap_or_default()
}

/// `Name (code)` / `Name (code) @ 41.3°N, …` → ("Name", "code") when the code
/// is exactly `len` lowercase letters.
fn paren_code(line: &str, len: usize) -> Option<(&str, &str)> {
    let open = line.find(" (")?;
    let rest = &line[open + 2..];
    let close = rest.find(')')?;
    let code = &rest[..close];
    if code.len() != len || !code.bytes().all(|b| b.is_ascii_lowercase()) {
        return None;
    }
    Some((line[..open].trim(), code))
}

/// Country `Albania (al)`, city `\tTirana (tia) @ …`, relay `\t\tal-tia-wg-001
/// (45.14…) - hosted by …`.
fn parse_relays(text: &str) -> Vec<Country> {
    let mut out: Vec<Country> = Vec::new();
    let mut country: Option<usize> = None;
    let mut city: Option<(usize, usize)> = None;
    for raw in text.lines() {
        if raw.trim().is_empty() {
            continue;
        }
        let depth = if raw.starts_with("\t\t") {
            2
        } else if raw.starts_with('\t') {
            1
        } else {
            0
        };
        let line = raw.trim();
        match depth {
            0 => match paren_code(line, 2) {
                Some((name, code)) => {
                    out.push(Country {
                        code: code.to_string(),
                        name: name.to_string(),
                        cities: Vec::new(),
                    });
                    country = Some(out.len() - 1);
                    city = None;
                }
                None => continue,
            },
            1 => {
                let Some(ci) = country else { continue };
                if let Some((name, code)) = paren_code(line, 3) {
                    out[ci].cities.push(City {
                        code: code.to_string(),
                        name: name.to_string(),
                        hosts: Vec::new(),
                    });
                    city = Some((ci, out[ci].cities.len() - 1));
                }
            }
            _ => {
                let Some((ci, ti)) = city else { continue };
                let host: String = line
                    .chars()
                    .take_while(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
                    .collect();
                if !host.is_empty() {
                    out[ci].cities[ti].hosts.push(host);
                }
            }
        }
    }
    out
}

/// `mullvad split-tunnel list` prints "Excluded PIDs:" then bare pids.
fn parse_pids(text: &str) -> Vec<u32> {
    text.lines()
        .filter_map(|l| l.trim().parse::<u32>().ok())
        .collect()
}

fn parse_pick(text: &str) -> Option<u32> {
    text.lines()
        .find_map(|l| l.trim().strip_prefix("PID:").and_then(|v| v.trim().parse().ok()))
}

/// The daemon's cached relay API copy: an absent/null `features.<method>` means
/// UNSUPPORTED, an object means supported; Shadowsocks support is a non-empty
/// `shadowsocks_extra_addr_in`. `mullvad relay list` carries none of this.
fn apply_features(inner: &mut Inner, text: &str) {
    inner.features_loaded = true;
    let Ok(doc) = serde_json::from_str::<Value>(text) else {
        return;
    };
    let Some(relays) = doc["wireguard"]["relays"].as_array() else {
        return;
    };
    for relay in relays {
        let Some(host) = relay["hostname"].as_str() else {
            continue;
        };
        let f = &relay["features"];
        let present = |k: &str| !f[k].is_null();
        if present("lwo") || present("lwo_v2") {
            inner.lwo.insert(host.to_string());
        }
        if present("quic") {
            inner.quic.insert(host.to_string());
        }
        if relay["shadowsocks_extra_addr_in"]
            .as_array()
            .map(|a| !a.is_empty())
            .unwrap_or(false)
        {
            inner.ss.insert(host.to_string());
        }
    }
}

/// Modes that only SOME relays support: udp2tcp / wireguard-port are port-level,
/// auto/off impose nothing.
fn mode_feature(mode: &str) -> &str {
    match mode {
        "lwo" | "quic" | "shadowsocks" => mode,
        _ => "",
    }
}

fn filter_relays(inner: &Inner) -> Vec<Country> {
    let feature = mode_feature(&inner.mode);
    if feature.is_empty() || !inner.features_loaded {
        return inner.relays.clone();
    }
    let set = match feature {
        "lwo" => &inner.lwo,
        "quic" => &inner.quic,
        _ => &inner.ss,
    };
    let mut out = Vec::new();
    for country in &inner.relays {
        let mut cities = Vec::new();
        for city in &country.cities {
            let hosts: Vec<String> = city
                .hosts
                .iter()
                .filter(|h| set.contains(*h))
                .cloned()
                .collect();
            if !hosts.is_empty() {
                cities.push(City {
                    code: city.code.clone(),
                    name: city.name.clone(),
                    hosts,
                });
            }
        }
        if !cities.is_empty() {
            out.push(Country {
                code: country.code.clone(),
                name: country.name.clone(),
                cities,
            });
        }
    }
    out
}

fn country_json(c: &Country) -> Value {
    json!({
        "code": c.code,
        "name": c.name,
        "cities": c.cities.iter().map(|t| json!({
            "code": t.code,
            "name": t.name,
            "hosts": t.hosts,
        })).collect::<Vec<_>>(),
    })
}

fn state_json(inner: &Inner) -> String {
    json!({
        "checked": inner.checked,
        "available": inner.available,
        "daemonUp": inner.daemon_up,
        "state": inner.state,
        "relay": inner.relay,
        "visibleLocation": inner.visible,
        "country": inner.country,
        "city": inner.city,
        "host": inner.host,
        "mode": inner.mode,
        "modeFeature": mode_feature(&inner.mode),
        "excluded": inner.excluded.iter()
            .map(|(pid, name)| json!({ "pid": pid, "name": name }))
            .collect::<Vec<_>>(),
        "relaysBusy": inner.relays_busy,
        "picking": inner.picking,
        "notice": inner.notice,
        "error": inner.error,
    })
    .to_string()
}

fn relays_json(inner: &Inner) -> String {
    json!({
        "relays": inner.relays.iter().map(country_json).collect::<Vec<_>>(),
        "filteredRelays": filter_relays(inner).iter().map(country_json).collect::<Vec<_>>(),
        "relaysLoaded": inner.relays_loaded,
        "featuresLoaded": inner.features_loaded,
        "modeFeature": mode_feature(&inner.mode),
    })
    .to_string()
}

// ── the CLI ───────────────────────────────────────────────────────────────

fn run(args: &[&str]) -> (bool, String, String) {
    match Command::new("mullvad").args(args).output() {
        Ok(o) => (
            o.status.success(),
            String::from_utf8_lossy(&o.stdout).into_owned(),
            String::from_utf8_lossy(&o.stderr).into_owned(),
        ),
        Err(e) => (false, String::new(), e.to_string()),
    }
}

/// PATH lookup instead of `sh -c 'command -v'`: one less fork, same answer.
fn which(name: &str) -> Option<String> {
    env::split_paths(&env::var_os("PATH")?)
        .map(|d| d.join(name))
        .find(|p| p.is_file())
        .map(|p| p.to_string_lossy().into_owned())
}

fn read_status() {
    let (ok, out, _) = run(&["status"]);
    let (state, relay, visible) = if ok {
        parse_status(&out)
    } else {
        ("unknown".to_string(), String::new(), String::new())
    };
    with(|i| {
        i.daemon_up = ok;
        i.state = state;
        i.relay = relay;
        i.visible = visible;
    });
}

fn read_settings() {
    let (ok, out, _) = run(&["relay", "get"]);
    if ok {
        let (cc, ci, host) = parse_constraints(&out);
        with(|i| {
            i.country = cc;
            i.city = ci;
            i.host = host;
        });
    }
    let (ok, out, _) = run(&["anti-censorship", "get"]);
    if ok {
        let mode = parse_mode(&out);
        with(|i| i.mode = mode);
    }
}

fn load_features() {
    let text = fs::read_to_string(RELAY_CACHE).unwrap_or_default();
    with(|i| {
        i.lwo.clear();
        i.quic.clear();
        i.ss.clear();
        if text.is_empty() {
            // No cache: no filtering, but never "still loading" forever.
            i.features_loaded = true;
            return;
        }
        apply_features(i, &text);
    });
}

fn load_relays(update: bool) {
    with(|i| {
        i.relays_busy = true;
        i.error.clear();
    });
    push_state();
    let mut error = String::new();
    if update {
        let (ok, _, stderr) = run(&["relay", "update"]);
        if ok {
            // `relay update` rewrites the cache file this module reads.
            load_features();
        } else {
            error = if stderr.trim().is_empty() {
                "relay update failed".to_string()
            } else {
                stderr.trim().to_string()
            };
        }
    }
    if error.is_empty() {
        let (ok, out, stderr) = run(&["relay", "list"]);
        if ok {
            let list = parse_relays(&out);
            with(|i| {
                i.relays_loaded = !list.is_empty();
                i.relays = list;
            });
        } else {
            error = if stderr.trim().is_empty() {
                "relay list failed".to_string()
            } else {
                stderr.trim().to_string()
            };
        }
    }
    with(|i| {
        i.relays_busy = false;
        if !error.is_empty() {
            i.error = error;
        }
    });
    push_state();
    push_relays();
}

fn proc_name(pid: u32) -> String {
    fs::read_to_string(format!("/proc/{pid}/comm"))
        .map(|s| s.trim().to_string())
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "?".to_string())
}

fn split_list() {
    let (ok, out, _) = run(&["split-tunnel", "list"]);
    let rows: Vec<(u32, String)> = if ok {
        parse_pids(&out).into_iter().map(|p| (p, proc_name(p))).collect()
    } else {
        Vec::new()
    };
    with(|i| i.excluded = rows);
    push_state();
}

fn split_action(args: &[&str]) {
    let (ok, _, stderr) = run(args);
    with(|i| {
        if !ok {
            i.notice = if stderr.trim().is_empty() {
                "bypass action failed".to_string()
            } else {
                stderr.trim().to_string()
            };
        }
    });
    split_list();
}

fn toggle_pid(pid: u32) {
    if pid == 0 {
        return;
    }
    let inside = with(|i| i.excluded.iter().any(|(p, _)| *p == pid));
    let action = if inside { "delete" } else { "add" };
    let text = pid.to_string();
    split_action(&["split-tunnel", action, &text]);
}

fn pick_window() {
    with(|i| {
        i.picking = true;
        i.notice.clear();
    });
    push_state();
    // `niri msg pick-window` BLOCKS until a window is clicked and prints
    // `PID: <n>`; Esc exits with nothing and nothing happens.
    let picked = Command::new("niri")
        .args(["msg", "pick-window"])
        .output()
        .ok()
        .filter(|o| o.status.success())
        .and_then(|o| parse_pick(&String::from_utf8_lossy(&o.stdout)));
    with(|i| i.picking = false);
    match picked {
        // A picked window is a TOGGLE: picking a bypassed one stops bypassing it.
        Some(pid) => toggle_pid(pid),
        // Cancelled (Esc): a no-op, and no notice — the picker is usually
        // dismissed on purpose, so a message would be noise.
        None => push_state(),
    }
}

fn action(cmd: &str) {
    if cmd.is_empty() {
        return;
    }
    with(|i| {
        i.error.clear();
        match cmd {
            "connect" => i.state = "connecting".to_string(),
            "disconnect" => i.state = "disconnecting".to_string(),
            _ => {}
        }
    });
    push_state();
    let (ok, _, stderr) = run(&[cmd]);
    if !ok {
        with(|i| {
            i.error = if stderr.trim().is_empty() {
                "command failed".to_string()
            } else {
                stderr.trim().to_string()
            };
        });
    }
    read_status();
    push_state();
}

/// `mullvad relay set location <cc> [<city>] [<hostname>]`, bare `any` clears.
/// The binary name is NOT part of these args: `run()` already execs `mullvad`.
fn location_args(cc: &str, ci: &str, host: &str) -> Vec<String> {
    let mut out: Vec<String> = vec!["relay".into(), "set".into(), "location".into()];
    if cc.is_empty() {
        out.push("any".into());
    } else {
        out.push(cc.into());
        if !ci.is_empty() {
            out.push(ci.into());
        }
        if !host.is_empty() {
            out.push(host.into());
        }
    }
    out
}

fn mode_args(mode: &str) -> Vec<String> {
    vec![
        "anti-censorship".into(),
        "set".into(),
        "mode".into(),
        mode.into(),
    ]
}

fn set_value(args: &Value) {
    let kind = args["kind"].as_str().unwrap_or("");
    let cmd: Vec<String> = match kind {
        "location" => location_args(
            args["country"].as_str().unwrap_or(""),
            args["city"].as_str().unwrap_or(""),
            args["host"].as_str().unwrap_or(""),
        ),
        "mode" => {
            let mode = args["mode"].as_str().unwrap_or("");
            if mode.is_empty() {
                return;
            }
            mode_args(mode)
        }
        other => {
            with(|i| i.error = format!("unknown setting {other:?}"));
            push_state();
            return;
        }
    };
    let refs: Vec<&str> = cmd.iter().map(|s| s.as_str()).collect();
    let (ok, _, stderr) = run(&refs);
    with(|i| {
        i.error.clear();
        if !ok {
            i.error = if stderr.trim().is_empty() {
                "setting failed".to_string()
            } else {
                stderr.trim().to_string()
            };
        }
    });
    read_settings();
    // The daemon normally reconnects itself on a tunnel-affecting setting;
    // `reconnect` while disconnected is a documented no-op, and skipping it
    // during a transition keeps us from reconnecting twice.
    let connected = with(|i| i.state == "connected");
    if ok && connected {
        run(&["reconnect"]);
    }
    read_status();
    push_state();
    push_relays();
}

fn probe() {
    let available = which("mullvad").is_some();
    with(|i| {
        i.checked = true;
        i.available = available;
        if !available {
            i.daemon_up = false;
        }
    });
    if available {
        read_status();
        read_settings();
        load_features();
        load_relays(false);
    }
    push_state();
    push_relays();
}

fn ensure_poll() {
    if POLLING.swap(true, Ordering::SeqCst) {
        return;
    }
    thread::spawn(|| {
        while ACTIVE.load(Ordering::SeqCst) {
            thread::sleep(Duration::from_millis(POLL_MS));
            if !ACTIVE.load(Ordering::SeqCst) {
                break;
            }
            let _guard = op_guard();
            read_status();
            push_state();
        }
        POLLING.store(false, Ordering::SeqCst);
    });
}

pub fn dispatch(op: &str, payload: &str) -> Result<String, String> {
    let args: Value = serde_json::from_str(payload).unwrap_or(Value::Null);
    // `stop` only flips a flag: it must never wait behind a `pick-window` that
    // is holding the op lock until the user clicks.
    if op == "stop" {
        ACTIVE.store(false, Ordering::SeqCst);
        return Ok(json!({ "ok": true }).to_string());
    }
    let _guard = op_guard();
    match op {
        // Startup.warm: availability + the first reads. Never at boot.
        "probe" => probe(),
        // Network panel opened: adopt the poll (probe first if the warm one has
        // not landed yet).
        "start" => {
            ACTIVE.store(true, Ordering::SeqCst);
            if !with(|i| i.checked) {
                probe();
            }
            // Instant state on open; the poll takes over from here.
            read_status();
            push_state();
            ensure_poll();
        }
        // Panel closed: no forks at all until the next open (handled above).
        "refresh" => {
            read_status();
            push_state();
        }
        "excluded" => split_list(),
        "relays" => load_relays(args["update"].as_bool().unwrap_or(false)),
        "action" => action(args["cmd"].as_str().unwrap_or("")),
        "set" => set_value(&args),
        "split" => {
            let pid = args["pid"].as_u64().unwrap_or(0) as u32;
            match args["op"].as_str().unwrap_or("") {
                "toggle" => toggle_pid(pid),
                "clear" => split_action(&["split-tunnel", "clear"]),
                "add" | "delete" if pid > 0 => {
                    let text = pid.to_string();
                    let what = args["op"].as_str().unwrap_or("add");
                    split_action(&["split-tunnel", what, &text]);
                }
                _ => {}
            }
        }
        "pick" => pick_window(),
        other => return Err(format!("unknown mullvad op {other:?}")),
    }
    Ok(json!({ "ok": true }).to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    const STATUS: &str = "Connected\n    Relay:                  fi-hel-wg-101\n    \
        Visible location:       Helsinki, Sweden\n    IPv4:                   10.64.0.1\n";

    #[test]
    fn cli_args_never_repeat_the_binary() {
        // `run()` execs `mullvad` itself. An argv that starts with the binary
        // name becomes `mullvad mullvad relay …` and the CLI answers
        // "unrecognized subcommand 'mullvad'" — the exact regression this test
        // exists for.
        let loc = location_args("fr", "par", "fr-par-wg-001");
        assert_eq!(loc, ["relay", "set", "location", "fr", "par", "fr-par-wg-001"]);
        assert_eq!(location_args("se", "", ""), ["relay", "set", "location", "se"]);
        assert_eq!(location_args("", "", ""), ["relay", "set", "location", "any"]);
        assert_eq!(mode_args("lwo"), ["anti-censorship", "set", "mode", "lwo"]);
        for argv in [loc, mode_args("lwo")] {
            assert_ne!(argv[0], "mullvad");
        }
    }

    #[test]
    fn status_parses_state_and_fields() {
        let (state, relay, visible) = parse_status(STATUS);
        assert_eq!(state, "connected");
        assert_eq!(relay, "fi-hel-wg-101");
        assert_eq!(visible, "Helsinki, Sweden");
        let (state, _, _) = parse_status("Blocked: no network\n");
        assert_eq!(state, "blocked");
        let (state, _, _) = parse_status("");
        assert_eq!(state, "unknown");
    }

    #[test]
    fn constraints_handle_bare_country_and_any() {
        let (cc, ci, host) = parse_constraints("    Location:               city hel, fi, hostname fi-hel-wg-101\n");
        assert_eq!((cc.as_str(), ci.as_str(), host.as_str()), ("fi", "hel", "fi-hel-wg-101"));
        let (cc, ci, host) = parse_constraints("    Location:               se\n");
        assert_eq!((cc.as_str(), ci.as_str(), host.as_str()), ("se", "", ""));
        let (cc, ci, host) = parse_constraints("    Location:               any\n");
        assert!(cc.is_empty() && ci.is_empty() && host.is_empty());
    }

    const RELAYS: &str = "Albania (al)\n\tTirana (tia) @ 41.3°N, 19.8°E\n\t\tal-tia-wg-001 (45.142.26.2, 51820) - hosted by …\n\t\tal-tia-wg-002 (45.142.26.3, 51820)\nSweden (se)\n\tHelsinki (hel) @ 60.1°N\n\t\tse-hel-wg-101 (1.2.3.4)\n";

    #[test]
    fn relays_parse_tree() {
        let list = parse_relays(RELAYS);
        assert_eq!(list.len(), 2);
        assert_eq!(list[0].code, "al");
        assert_eq!(list[0].cities[0].code, "tia");
        assert_eq!(list[0].cities[0].hosts, ["al-tia-wg-001", "al-tia-wg-002"]);
        assert_eq!(list[1].cities[0].name, "Helsinki");
        assert_eq!(parse_mode("mode: lwo\n"), "lwo");
        assert_eq!(parse_pids("Excluded PIDs:\n123\n456\n"), vec![123, 456]);
        assert_eq!(parse_pick("some line\nPID: 4242\n"), Some(4242));
    }

    #[test]
    fn features_filter_the_tree_per_mode() {
        let doc = r#"{"wireguard":{"relays":[
            {"hostname":"a","features":{"lwo":{}},"shadowsocks_extra_addr_in":[]},
            {"hostname":"b","features":{"lwo":null,"quic":{}},"shadowsocks_extra_addr_in":["1.2.3.4"]},
            {"hostname":"c","features":{},"shadowsocks_extra_addr_in":[]}
        ]}}"#;
        let mut inner = Inner {
            mode: "lwo".into(),
            features_loaded: true,
            ..Inner::default()
        };
        apply_features(&mut inner, doc);
        assert!(inner.lwo.contains("a") && !inner.lwo.contains("b"));
        assert!(inner.quic.contains("b"));
        assert!(inner.ss.contains("b"));

        inner.relays = vec![Country {
            code: "al".into(),
            name: "Albania".into(),
            cities: vec![City {
                code: "tia".into(),
                name: "Tirana".into(),
                hosts: vec!["a".into(), "b".into(), "c".into()],
            }],
        }];
        let filtered = filter_relays(&inner);
        assert_eq!(filtered[0].cities[0].hosts, ["a"]);
        // A mode no relay supports drops the whole tree instead of showing it
        // unfiltered (Turkey has zero LWO relays).
        inner.mode = "quic".into();
        assert_eq!(filter_relays(&inner)[0].cities[0].hosts, ["b"]);
        inner.mode = "auto".into();
        assert_eq!(filter_relays(&inner)[0].cities[0].hosts.len(), 3);
    }
}
