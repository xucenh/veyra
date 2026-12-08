//! Desktop metadata: the canonical owner of what an application is.
//!
//! One module owns discovery, parsing, indexing, ranking and the usage cache.
//! The shell asks for rows and renders them; it never parses a `.desktop` file
//! or sorts an application list. Taskbar icon lookups still read Quickshell's
//! `DesktopEntries`; every other consumer (launcher, Mullvad bypass list, MIME
//! handlers) goes through here, because Quickshell's index has no flatpak
//! export dirs (`services/Apps.qml`).
//!
//! Wire ops (all on the control connection's own thread, like `mime.*`):
//!   `desktop.state` → {ready, count, terminal}
//!   `desktop.query {request_id, query, limit, include_hidden}` → {request_id, query, rows, total}
//!   `desktop.bump {app_id}` → {count, last_used}
//! Every reply carries `error` instead of failing the socket.
//!
//! Rows carry the theme icon NAME only: icon bytes never travel over IPC.
//!
//! Threads: the index is `Arc<Index>` behind an `RwLock`, swapped by a rebuild
//! worker that watches the application directories (inotify, debounced) or by
//! an inline first scan. A scan captures a generation before it starts and only
//! publishes if no newer scan began, so a stale build can never overwrite a
//! fresh one. Queries clone the Arc and rank OUTSIDE the lock; no lock is ever
//! held across filesystem or SQLite work.

pub mod bench;
mod index;
mod parse;
mod query;

use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock, RwLock};
use std::time::{Duration, SystemTime};

use serde_json::{json, Value};

use index::Index;
use query::Usage;

/// Rows returned by one query. The shell renders a handful; the cap only keeps
/// a pathological reply small.
const ROW_LIMIT: usize = 200;
/// Quiet window for the directory watcher: one flatpak install writes a burst.
const DEBOUNCE: Duration = Duration::from_millis(250);

fn slot() -> &'static RwLock<Option<Arc<Index>>> {
    static SLOT: OnceLock<RwLock<Option<Arc<Index>>>> = OnceLock::new();
    SLOT.get_or_init(|| RwLock::new(None))
}

/// Bumped by every scan start. A build publishes only when it is still the
/// newest, so two racing scans cannot install an older snapshot.
static GENERATION: AtomicU64 = AtomicU64::new(0);

/// Usage lives OUTSIDE the index: a rebuild never loses counts, and a bump
/// never touches the index lock.
fn usage() -> &'static Mutex<Usage> {
    static USAGE: OnceLock<Mutex<Usage>> = OnceLock::new();
    USAGE.get_or_init(|| Mutex::new(seed_usage()))
}

fn lock_usage() -> std::sync::MutexGuard<'static, Usage> {
    usage().lock().unwrap_or_else(|e| e.into_inner())
}

fn seed_usage() -> Usage {
    let mut u = Usage::default();
    if let Ok(rows) = crate::store::launcher_usage_rows() {
        for (id, count, last) in rows {
            u.apply(&id, count, last);
        }
    }
    u
}

// ── environment adapter (the only place that reads the environment) ─────────
//
// `index`/`parse`/`query` take their inputs as parameters, so tests never touch
// process-global state and can run in parallel.

fn env(var: &str) -> Option<String> {
    std::env::var(var).ok().filter(|v| !v.is_empty())
}

fn home() -> PathBuf {
    env("HOME").map(PathBuf::from).unwrap_or_default()
}

/// Application dirs in precedence order (see `index::dirs`). `VEYRA_DESKTOP_DIRS`
/// replaces the whole list for a fixture test.
pub fn dirs() -> Vec<PathBuf> {
    if let Some(list) = env("VEYRA_DESKTOP_DIRS") {
        return list
            .split(':')
            .filter(|p| !p.is_empty())
            .map(PathBuf::from)
            .collect();
    }
    let data_home = env("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".local/share"));
    let data_dirs: Vec<PathBuf> = env("XDG_DATA_DIRS")
        .unwrap_or_else(|| "/usr/local/share:/usr/share".into())
        .split(':')
        .filter(|p| !p.is_empty())
        .map(PathBuf::from)
        .collect();
    index::dirs(&data_home, &data_dirs, &home())
}

/// `LC_ALL` → `LC_MESSAGES` → `LANG`, resolved once per scan.
pub fn locale() -> String {
    env("VEYRA_DESKTOP_LOCALE")
        .or_else(|| env("LC_ALL"))
        .or_else(|| env("LC_MESSAGES"))
        .or_else(|| env("LANG"))
        .unwrap_or_default()
}

fn on_path(exe: &str) -> bool {
    let p = std::path::Path::new(exe);
    if p.is_absolute() {
        return p.is_file();
    }
    std::env::split_paths(&env("PATH").unwrap_or_default()).any(|d| d.join(exe).is_file())
}

/// The user's terminal (`TERMINAL`, else a known emulator), resolved by a PATH
/// scan instead of the boot `sh -c` fork the shell used to pay for.
fn terminal() -> String {
    if let Some(t) = env("TERMINAL") {
        if on_path(&t) {
            return t;
        }
    }
    for t in ["kitty", "foot", "alacritty", "wezterm", "ghostty", "xterm"] {
        if on_path(t) {
            return t.to_string();
        }
    }
    String::new()
}

// ── index lifecycle ────────────────────────────────────────────────────────

fn current() -> Option<Arc<Index>> {
    slot()
        .read()
        .unwrap_or_else(|e| e.into_inner())
        .as_ref()
        .cloned()
}

/// Scans and publishes, unless a newer scan started meanwhile.
fn rebuild() -> Arc<Index> {
    let generation = GENERATION.fetch_add(1, Ordering::SeqCst) + 1;
    let built = Arc::new(index::scan(&dirs(), &locale()));
    if GENERATION.load(Ordering::SeqCst) == generation {
        *slot().write().unwrap_or_else(|e| e.into_inner()) = Some(built.clone());
        return built;
    }
    current().unwrap_or(built)
}

/// True when the directory list, or the mtime of any directory in it, differs
/// from the last check.
///
/// A directory CREATED after `watch::dir_changed` armed its watches (a first
/// `flatpak install --user` makes one) fires no event we are subscribed to, so
/// the index would serve a stale list until the daemon restarted. Re-statging
/// costs a handful of stats per query and makes a new install appear the next
/// time a panel opens.
fn changed_on_disk() -> bool {
    static LAST: OnceLock<Mutex<Vec<(PathBuf, Option<SystemTime>)>>> = OnceLock::new();
    let now: Vec<(PathBuf, Option<SystemTime>)> = dirs()
        .into_iter()
        .map(|d| {
            let m = fs::metadata(&d).and_then(|m| m.modified()).ok();
            (d, m)
        })
        .collect();
    let mut last = LAST
        .get_or_init(|| Mutex::new(Vec::new()))
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    if *last == now {
        return false;
    }
    *last = now;
    true
}

fn ensure() -> Arc<Index> {
    match current() {
        Some(index) if !changed_on_disk() => index,
        _ => rebuild(),
    }
}

/// Background rebuild on a directory change. Blocks in inotify at idle: no
/// timer, no polling.
pub fn daemon() -> Result<(), String> {
    crate::watch::dir_changed(dirs(), DEBOUNCE, || {
        rebuild();
    });
    Ok(())
}

/// Display name for an application id, from the live index. Empty when the
/// index is cold or does not know the id; callers fall back to the id itself.
/// (The MIME scorer's last tier asks here instead of duplicating app names.)
pub fn app_name(id: &str) -> String {
    if id.is_empty() {
        return String::new();
    }
    let Some(index) = current() else {
        return String::new();
    };
    index
        .entries
        .iter()
        .find(|e| e.id == id)
        .map(|e| e.name.clone())
        .unwrap_or_default()
}

// ── wire ───────────────────────────────────────────────────────────────────

fn row(entry: &parse::Entry) -> Value {
    json!({
        "id": entry.id,
        "name": entry.name,
        "icon": entry.icon,
        "startupClass": entry.startup_class,
        "command": entry.command,
        "workingDirectory": entry.working_directory,
        "runInTerminal": entry.run_in_terminal,
        "noDisplay": entry.no_display,
    })
}

pub fn dispatch(op: &str, args: &str) -> Result<String, String> {
    let a: Value = if args.trim().is_empty() {
        json!({})
    } else {
        serde_json::from_str(args).map_err(|e| format!("bad args: {e}"))?
    };
    match op {
        "state" => {
            // Warm path: start the first scan in the background so the first
            // panel open is already answered from memory.
            if current().is_none() {
                std::thread::spawn(|| {
                    rebuild();
                });
            }
            let ready = current();
            Ok(json!({
                "ready": ready.is_some(),
                "count": ready.map(|i| i.entries.len()).unwrap_or(0),
                "terminal": terminal(),
            })
            .to_string())
        }
        "query" => {
            let request_id = a["request_id"].as_i64().unwrap_or(0);
            let text = a["query"].as_str().unwrap_or("").to_string();
            let limit = a["limit"]
                .as_u64()
                .map(|v| (v as usize).clamp(1, 1000))
                .unwrap_or(ROW_LIMIT);
            let index = ensure();
            // A launcher row is an app you can pick; `Apps` asks for the hidden
            // ones too, because MIME handler names come from those files.
            let include_hidden = a["include_hidden"].as_bool().unwrap_or(false);
            // Rank without holding the index lock; usage is its own short lock.
            let (total, rows) = {
                let usage = lock_usage();
                let (total, hits) = query::page(&index.entries, &usage, &text, limit, include_hidden);
                let rows: Vec<Value> = hits.iter().map(|e| row(e)).collect();
                (total, rows)
            };
            Ok(json!({
                "request_id": request_id,
                "query": text,
                "rows": rows,
                "total": total,
            })
            .to_string())
        }
        "bump" => {
            let app_id = a["app_id"].as_str().unwrap_or("");
            if app_id.is_empty() {
                return Ok(json!({ "error": "desktop.bump: empty app_id" }).to_string());
            }
            match crate::store::launcher_bump_id(app_id) {
                Ok((count, last)) => {
                    lock_usage().apply(app_id, count, last);
                    Ok(json!({ "count": count, "last_used": last }).to_string())
                }
                Err(e) => Ok(json!({ "error": e }).to_string()),
            }
        }
        other => Ok(json!({ "error": format!("unknown desktop op {other:?}") }).to_string()),
    }
}
