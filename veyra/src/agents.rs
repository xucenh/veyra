//! Agent session control for the shell's Agents panel.
//!
//! Hermes and omp are two independent agents with two unrelated stores: Hermes
//! keeps conversations in SQLite (`~/.hermes/state.db`), omp keeps one JSONL
//! per conversation under `~/.omp/agent/sessions/`. Both are DISPLAYED here,
//! never owned: Hermes' WAL database is opened read-only (a live curator
//! process writes it), omp files are only ever read or, on an explicit delete,
//! removed by path.
//!
//! Everything that forks or opens a file lives in this module so the QML side
//! stays a thin client (AGENTS.md: backend in veyra). Ops answer on the
//! control connection's own thread, like `mime.`/`desktop.`; nothing here
//! touches the store's writer thread.
//!
//! Terminal launches are `Command::spawn` (never `.output()`): kitty is a
//! long-lived GUI process, and a reaper thread waits for it so the daemon does
//! not accumulate zombies. A reaper is deliberately chosen over double-fork:
//! the daemon is multi-threaded, and fork() in that state is the classic way to
//! deadlock a child before exec.
//!
//! Wire (through `Store.rpc`, `agents.` prefix added by the caller):
//!   agents.status          -> health strip numbers
//!   agents.hermes.list     -> {sessions:[...]} newest first
//!   agents.hermes.delete   -> {ok:true} (spawns `hermes sessions delete`)
//!   agents.hermes.new      -> {ok:true} (kitty + hermes chat)
//!   agents.hermes.open     -> {ok:true} (kitty + hermes chat --resume)
//!   agents.omp.list        -> {sessions:[...]} newest first
//!   agents.omp.open        -> {ok:true} (kitty + omp --resume)
//!   agents.omp.new         -> {ok:true} (kitty + omp)
//!   agents.omp.delete      -> {ok:true} (explicit path, validated)
//!
//! Every reply is JSON; failures use `{"error":"…"}` through `control.rs`.
//!
//! Env overrides (tests only): `VEYRA_HERMES_DB`, `VEYRA_OMP_DIR`.

use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::os::raw::c_char;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::Duration;

use rusqlite::{Connection, OpenFlags};
use serde_json::{json, Value};

const DEFAULT_LIMIT: i64 = 60;
const MAX_LIMIT: i64 = 500;
const OMP_HEAD_BYTES: u64 = 4096;

fn env(var: &str) -> Option<String> {
    std::env::var(var).ok().filter(|v| !v.is_empty())
}

fn home() -> PathBuf {
    env("HOME").map(PathBuf::from).unwrap_or_default()
}

fn hermes_db_path() -> PathBuf {
    env("VEYRA_HERMES_DB")
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".hermes/state.db"))
}

fn omp_sessions_dir() -> PathBuf {
    env("VEYRA_OMP_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".omp/agent/sessions"))
}

fn arg_text(a: &Value, key: &str) -> String {
    a.get(key)
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string()
}

fn arg_limit(a: &Value) -> i64 {
    a.get("limit")
        .and_then(Value::as_u64)
        .map(|v| (v as i64).clamp(1, MAX_LIMIT))
        .unwrap_or(DEFAULT_LIMIT)
}

fn args(args: &str) -> Result<Value, String> {
    if args.trim().is_empty() {
        Ok(json!({}))
    } else {
        serde_json::from_str(args).map_err(|e| format!("bad args: {e}"))
    }
}

/// Trim/space-collapse text and cut it to `max` CHARS (not bytes: session
/// titles are user text and must not split a UTF-8 sequence).
fn one_line(text: &str, max: usize) -> String {
    let mut out = String::new();
    let mut pending_space = false;
    for ch in text.trim().chars() {
        if ch.is_whitespace() {
            pending_space = !out.is_empty();
            continue;
        }
        if out.chars().count() >= max {
            break;
        }
        if pending_space && out.chars().count() < max {
            out.push(' ');
        }
        pending_space = false;
        out.push(ch);
    }
    out
}

/// Hermes' title rule: an explicit display name wins, otherwise the first user
/// message is the best label the store has. Both empty means the caller (the
/// list op) falls back to the session id.
fn hermes_title(display_name: &str, first_user: Option<&str>) -> String {
    let name = display_name.trim();
    if !name.is_empty() {
        return name.to_string();
    }
    first_user.map(|t| one_line(t, 60)).unwrap_or_default()
}

/// What the first 4 KB of an omp session file says about it.
#[derive(Debug, Default, PartialEq, Eq)]
struct OmpHeader {
    title: Option<String>,
    cwd: Option<String>,
    id: Option<String>,
}

fn omp_content_text(content: &Value) -> Option<String> {
    if let Some(s) = content.as_str() {
        if !s.trim().is_empty() {
            return Some(s.to_string());
        }
    }
    let parts = content.as_array()?;
    let mut out = String::new();
    for part in parts {
        if let Some(t) = part.get("text").and_then(Value::as_str) {
            if !out.is_empty() {
                out.push(' ');
            }
            out.push_str(t);
        }
    }
    (!out.trim().is_empty()).then_some(out)
}

/// Parse the session header lines plus, when the title is absent, the first
/// user message that fits in the read window. Pure on purpose: the panel's
/// title fallback is the one thing about omp's on-disk format that breaks
/// quietly when the CLI changes it.
fn parse_omp_header(text: &str) -> OmpHeader {
    let mut out = OmpHeader::default();
    let mut first_user: Option<String> = None;
    for line in text.lines() {
        let Ok(v) = serde_json::from_str::<Value>(line) else {
            continue;
        };
        match v.get("type").and_then(Value::as_str) {
            Some("title") => {
                if out.title.as_deref().unwrap_or("").is_empty() {
                    let t = v.get("title").and_then(Value::as_str).unwrap_or("").trim();
                    if !t.is_empty() {
                        out.title = Some(t.to_string());
                    }
                }
            }
            Some("session") => {
                if out.id.is_none() {
                    out.id = v
                        .get("id")
                        .and_then(Value::as_str)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string);
                }
                if out.cwd.is_none() {
                    out.cwd = v
                        .get("cwd")
                        .and_then(Value::as_str)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string);
                }
                if out.title.as_deref().unwrap_or("").is_empty() {
                    let t = v.get("title").and_then(Value::as_str).unwrap_or("").trim();
                    if !t.is_empty() {
                        out.title = Some(t.to_string());
                    }
                }
            }
            Some("message") if first_user.is_none() => {
                let message = &v["message"];
                if message.get("role").and_then(Value::as_str) == Some("user") {
                    first_user = omp_content_text(&message["content"]);
                }
            }
            _ => {}
        }
    }
    if out.title.as_deref().unwrap_or("").is_empty() {
        if let Some(text) = first_user {
            let title = one_line(&text, 60);
            if !title.is_empty() {
                out.title = Some(title);
            }
        }
    }
    out
}

fn omp_id_from_filename(name: &str) -> Option<String> {
    let stem = name.strip_suffix(".jsonl")?;
    // `<timestamp>_<uuid>.jsonl`: the timestamp itself contains no `_`.
    stem.rsplit_once('_')
        .map(|(_, id)| id.to_string())
        .filter(|id| !id.is_empty())
}

fn omp_session_exists(id: &str) -> bool {
    // Cheap check against the same scan the list uses: a directory walk keyed by
    // the id suffix in the filename. No header read (the id is in the name).
    let dir = omp_sessions_dir();
    let Ok(projects) = fs::read_dir(&dir) else {
        return false;
    };
    for project in projects.flatten() {
        let Ok(entries) = fs::read_dir(project.path()) else {
            continue;
        };
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if omp_id_from_filename(&name).as_deref() == Some(id) {
                return true;
            }
        }
    }
    false
}

fn read_head(path: &Path, max: u64) -> String {
    let Ok(file) = fs::File::open(path) else {
        return String::new();
    };
    let mut bytes = Vec::new();
    let _ = file.take(max).read_to_end(&mut bytes);
    String::from_utf8_lossy(&bytes).into_owned()
}

fn hermes_db() -> Result<Connection, String> {
    let path = hermes_db_path();
    if !path.exists() {
        return Err(format!("hermes state.db not found at {}", path.display()));
    }
    let text = path
        .to_str()
        .ok_or_else(|| "hermes state.db path is not UTF-8".to_string())?;
    // `mode=ro` is the only safe opening: Hermes' own gateway keeps a WAL
    // writer live, so a read-write handle would fight it for the write lock.
    let uri = format!("file:{text}?mode=ro");
    let conn = Connection::open_with_flags(
        uri,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_URI,
    )
    .map_err(|e| format!("open hermes db: {e}"))?;
    conn.busy_timeout(Duration::from_millis(500))
        .map_err(|e| format!("hermes db busy timeout: {e}"))?;
    Ok(conn)
}

fn hermes_cwd(id: &str) -> Option<String> {
    let conn = hermes_db().ok()?;
    conn.query_row(
        "SELECT cwd FROM sessions WHERE id = ?1",
        [id],
        |row| row.get::<_, Option<String>>(0),
    )
    .ok()
    .flatten()
    .filter(|cwd| !cwd.is_empty())
}

fn hermes_list(a: &Value) -> Result<String, String> {
    let limit = arg_limit(a);
    let conn = hermes_db()?;
    // One joined query: the first user message of each session is a correlated
    // subquery, so N sessions cost one statement instead of N+1.
    let mut stmt = conn
        .prepare(
            "SELECT s.id, s.source, s.display_name, s.model, s.cwd,
                    s.started_at, s.ended_at, s.message_count,
                    s.estimated_cost_usd, s.pinned, s.archived,
                    (SELECT m.content FROM messages m
                      WHERE m.session_id = s.id AND m.role = 'user'
                        AND m.content IS NOT NULL AND m.content <> ''
                      ORDER BY m.timestamp ASC, m.id ASC LIMIT 1)
               FROM sessions s
              WHERE s.hidden = 0
              ORDER BY s.started_at DESC
              LIMIT ?1",
        )
        .map_err(|e| format!("prepare hermes list: {e}"))?;

    let rows = stmt
        .query_map([limit], |row| {
            let id: String = row.get(0)?;
            let display_name: Option<String> = row.get(2)?;
            let first_user: Option<String> = row.get(11)?;
            let mut title = hermes_title(
                display_name.as_deref().unwrap_or(""),
                first_user.as_deref(),
            );
            if title.is_empty() {
                title = id.clone();
            }
            Ok(json!({
                "id": id,
                "title": title,
                "source": row.get::<_, Option<String>>(1)?.unwrap_or_default(),
                "model": row.get::<_, Option<String>>(3)?.unwrap_or_default(),
                "cwd": row.get::<_, Option<String>>(4)?.unwrap_or_default(),
                "started_at": row.get::<_, Option<f64>>(5)?.unwrap_or(0.0),
                "ended_at": row.get::<_, Option<f64>>(6)?,
                "message_count": row.get::<_, Option<i64>>(7)?.unwrap_or(0),
                "cost": row.get::<_, Option<f64>>(8)?,
                "pinned": row.get::<_, i64>(9).unwrap_or(0) != 0,
                "archived": row.get::<_, i64>(10).unwrap_or(0) != 0,
            }))
        })
        .map_err(|e| format!("query hermes sessions: {e}"))?;

    let mut out = Vec::new();
    for row in rows {
        out.push(row.map_err(|e| format!("read hermes session: {e}"))?);
    }
    Ok(json!({ "sessions": out }).to_string())
}

fn hermes_count() -> Result<i64, String> {
    let conn = hermes_db()?;
    conn.query_row("SELECT COUNT(*) FROM sessions", [], |row| row.get(0))
        .map_err(|e| format!("count hermes sessions: {e}"))
}

fn hermes_delete(a: &Value) -> Result<String, String> {
    let id = arg_text(a, "id");
    if id.is_empty() {
        return Err("agents.hermes.delete: missing id".into());
    }
    let out = Command::new("hermes")
        .args(["sessions", "delete", &id, "--yes"])
        .output()
        .map_err(|e| format!("run hermes sessions delete: {e}"))?;
    if out.status.success() {
        return Ok(json!({ "ok": true }).to_string());
    }
    let stderr = String::from_utf8_lossy(&out.stderr);
    let message = stderr.trim();
    Err(if message.is_empty() {
        format!("hermes sessions delete exited with {}", out.status)
    } else {
        message.to_string()
    })
}

/// Spawn kitty and hand it a reaper. Nothing about the terminal is ours after
/// this point: kitty owns its window, and the daemon only needs the child
/// reaped. `--directory` keeps file tools scoped to the session's cwd without
/// a shell (`cd … && …` would reintroduce quoting bugs).
fn spawn_kitty(argv: Vec<String>) -> Result<(), String> {
    let mut cmd = Command::new("kitty");
    cmd.args(&argv)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    let mut child = cmd.spawn().map_err(|e| format!("spawn kitty: {e}"))?;
    thread::spawn(move || {
        let _ = child.wait();
    });
    Ok(())
}

fn hermes_new(a: &Value) -> Result<String, String> {
    let cwd = arg_text(a, "cwd");
    let title = arg_text(a, "title");
    let mut argv: Vec<String> = Vec::new();
    if !cwd.is_empty() {
        argv.push("--directory".into());
        argv.push(cwd);
    }
    argv.push("hermes".into());
    argv.push("chat".into());
    if !title.is_empty() {
        // Named thread semantics: `-c <title> --create-if-missing` sends to an
        // existing conversation of that name or starts it, which is what the
        // panel's "new session" form promises.
        argv.push("-c".into());
        argv.push(title);
        argv.push("--create-if-missing".into());
    }
    if a.get("yolo").and_then(Value::as_bool).unwrap_or(false) {
        argv.push("--yolo".into());
    }
    spawn_kitty(argv)?;
    Ok(json!({ "ok": true }).to_string())
}

fn hermes_open(a: &Value) -> Result<String, String> {
    let id = arg_text(a, "id");
    if id.is_empty() {
        return Err("agents.hermes.open: missing id".into());
    }
    let cwd = hermes_cwd(&id).unwrap_or_default();
    let mut argv: Vec<String> = Vec::new();
    if !cwd.is_empty() {
        argv.push("--directory".into());
        argv.push(cwd.clone());
    }
    argv.push("hermes".into());
    argv.push("chat".into());
    argv.push("--resume".into());
    argv.push(id);
    if !cwd.is_empty() {
        // Scopes `--resume latest`-style lookups to the recorded workspace;
        // also the explicit cwd the session ran in.
        argv.push("--in".into());
        argv.push(cwd);
    }
    spawn_kitty(argv)?;
    Ok(json!({ "ok": true }).to_string())
}

fn omp_list(a: &Value) -> Result<String, String> {
    let limit = arg_limit(a) as usize;
    let dir = omp_sessions_dir();
    let projects = fs::read_dir(&dir).map_err(|e| format!("read {}: {e}", dir.display()))?;

    let mut out: Vec<Value> = Vec::new();
    for project in projects {
        let Ok(project) = project else { continue };
        let Ok(kind) = project.file_type() else {
            continue;
        };
        if !kind.is_dir() {
            continue;
        }
        let project_name = project.file_name().to_string_lossy().to_string();
        // `-Archive` is omp's own parking lot, not a project. Sidecar dirs
        // (`<stem>/` holding changes.jsonl) are directories and never match
        // the `.jsonl` file filter below.
        if project_name == "-Archive" || project_name.ends_with("-Archive") {
            continue;
        }
        let entries = match fs::read_dir(project.path()) {
            Ok(iter) => iter,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let Ok(kind) = entry.file_type() else { continue };
            if !kind.is_file() {
                continue;
            }
            let file_name = entry.file_name().to_string_lossy().to_string();
            if !file_name.ends_with(".jsonl") {
                continue;
            }
            let path = entry.path();
            let Ok(meta) = entry.metadata() else { continue };
            let mtime = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_secs_f64())
                .unwrap_or(0.0);
            let header = parse_omp_header(&read_head(&path, OMP_HEAD_BYTES));
            let id = header
                .id
                .clone()
                .or_else(|| omp_id_from_filename(&file_name))
                .unwrap_or_else(|| file_name.clone());
            let title = header
                .title
                .filter(|t| !t.is_empty())
                .unwrap_or_else(|| "(untitled)".to_string());
            out.push(json!({
                "id": id,
                "title": title,
                "cwd": header.cwd.unwrap_or_default(),
                "project": project_name,
                "path": path.to_string_lossy(),
                "mtime": mtime,
                "size": meta.len(),
            }));
        }
    }
    out.sort_by(|a, b| {
        b["mtime"]
            .as_f64()
            .unwrap_or(0.0)
            .total_cmp(&a["mtime"].as_f64().unwrap_or(0.0))
    });
    out.truncate(limit);
    Ok(json!({ "sessions": out }).to_string())
}

fn omp_open(a: &Value) -> Result<String, String> {
    let id = arg_text(a, "id");
    if id.is_empty() {
        return Err("agents.omp.open: missing id".into());
    }
    let cwd = arg_text(a, "cwd");
    // A bogus id would open a kitty that dies with omp's "no such session",
    // leaving the user staring at a closed window and no explanation. Reject it
    // here instead, where the panel can show the error on the row it came from.
    if !omp_session_exists(&id) {
        return Err(format!("agents.omp.open: no session {id:?}"));
    }
    let mut argv: Vec<String> = Vec::new();
    if !cwd.is_empty() {
        argv.push("--directory".into());
        argv.push(cwd.clone());
    }
    argv.push("omp".into());
    argv.push("--resume".into());
    argv.push(id);
    if !cwd.is_empty() {
        argv.push("--cwd".into());
        argv.push(cwd);
    }
    spawn_kitty(argv)?;
    Ok(json!({ "ok": true }).to_string())
}

fn omp_new(a: &Value) -> Result<String, String> {
    let cwd = arg_text(a, "cwd");
    let mut argv: Vec<String> = Vec::new();
    if !cwd.is_empty() {
        argv.push("--directory".into());
        argv.push(cwd);
    }
    argv.push("omp".into());
    spawn_kitty(argv)?;
    Ok(json!({ "ok": true }).to_string())
}

/// omp has no CLI delete command. The panel therefore sends the exact `path`
/// returned by `omp.list`; both the session file and its sidecar dir are
/// removed, after canonicalizing against the sessions root so a crafted path
/// cannot reach outside it.
fn omp_delete(a: &Value) -> Result<String, String> {
    let raw = arg_text(a, "path");
    if raw.is_empty() {
        return Err("agents.omp.delete: missing path".into());
    }
    let base = fs::canonicalize(omp_sessions_dir())
        .map_err(|e| format!("resolve omp sessions dir: {e}"))?;
    let path = fs::canonicalize(&raw).map_err(|e| format!("resolve session path: {e}"))?;
    if !path.starts_with(&base) || path.extension().and_then(|e| e.to_str()) != Some("jsonl") {
        return Err("agents.omp.delete: path is not an omp session".into());
    }
    fs::remove_file(&path).map_err(|e| format!("delete {}: {e}", path.display()))?;
    for dir in [path.with_extension(""), PathBuf::from(format!("{}.d", path.with_extension("").display()))] {
        if dir.is_dir() {
            let _ = fs::remove_dir_all(&dir);
        }
    }
    Ok(json!({ "ok": true }).to_string())
}

#[repr(C)]
#[allow(dead_code)] // full kernel layout; only the counters below are read
struct StatVfs {
    f_bsize: u64,
    f_frsize: u64,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_favail: u64,
    f_fsid: u64,
    f_flag: u64,
    f_namemax: u64,
    __f_spare: [i32; 6],
}

extern "C" {
    fn statvfs(path: *const c_char, buf: *mut StatVfs) -> i32;
}

fn disk_usage() -> (u64, u64) {
    // statvfs, not `df`: the panel refreshes every few seconds and a fork per
    // tick is exactly the kind of background cost AGENTS.md forbids.
    let root = b"/\0";
    let mut buf = std::mem::MaybeUninit::<StatVfs>::uninit();
    // SAFETY: `root` is a NUL-terminated path and `buf` is a correctly sized
    // out-parameter for the C struct declared above.
    let rc = unsafe { statvfs(root.as_ptr() as *const c_char, buf.as_mut_ptr()) };
    if rc != 0 {
        return (0, 0);
    }
    // SAFETY: statvfs returned 0, so it initialized the whole struct.
    let v = unsafe { buf.assume_init() };
    let unit = if v.f_frsize != 0 { v.f_frsize } else { v.f_bsize };
    let total = v.f_blocks.saturating_mul(unit);
    let free = v.f_bfree.saturating_mul(unit);
    (total.saturating_sub(free), total)
}

fn uptime_s() -> f64 {
    fs::read_to_string("/proc/uptime")
        .ok()
        .and_then(|t| t.split_whitespace().next().and_then(|v| v.parse().ok()))
        .unwrap_or(0.0)
}

fn load1() -> f64 {
    fs::read_to_string("/proc/loadavg")
        .ok()
        .and_then(|t| t.split_whitespace().next().and_then(|v| v.parse().ok()))
        .unwrap_or(0.0)
}

fn meminfo() -> (u64, u64) {
    let Ok(text) = fs::read_to_string("/proc/meminfo") else {
        return (0, 0);
    };
    let mut total_kb = 0u64;
    let mut available_kb = 0u64;
    let mut free_kb = 0u64;
    for line in text.lines() {
        let mut parts = line.split_whitespace();
        let Some(key) = parts.next() else { continue };
        let Some(value) = parts.next().and_then(|v| v.parse::<u64>().ok()) else {
            continue;
        };
        match key {
            "MemTotal:" => total_kb = value,
            "MemAvailable:" => available_kb = value,
            "MemFree:" => free_kb = value,
            _ => {}
        }
    }
    if available_kb == 0 {
        available_kb = free_kb;
    }
    let total = total_kb.saturating_mul(1024);
    let used = total.saturating_sub(available_kb.saturating_mul(1024));
    (used, total)
}

fn omp_running() -> u64 {
    let Ok(entries) = fs::read_dir("/proc") else {
        return 0;
    };
    let mut count = 0u64;
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(pid) = name.to_str() else { continue };
        if !pid.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let comm = entry.path().join("comm");
        if fs::read_to_string(comm)
            .map(|c| c.trim() == "omp")
            .unwrap_or(false)
        {
            count += 1;
        }
    }
    count
}

fn hermes_gateway() -> Option<Value> {
    let path = home().join(".hermes/gateway.sock");
    let mut stream = UnixStream::connect(path).ok()?;
    let timeout = Some(Duration::from_millis(400));
    let _ = stream.set_read_timeout(timeout);
    let _ = stream.set_write_timeout(timeout);
    stream
        .write_all(b"{\"verb\":\"status\",\"id\":1}\n")
        .and_then(|_| stream.flush())
        .ok()?;
    let mut line = String::new();
    BufReader::new(stream).read_line(&mut line).ok()?;
    let reply: Value = serde_json::from_str(line.trim()).ok()?;
    let result = &reply["result"];
    if result.is_null() {
        return None;
    }
    Some(json!({
        "pid": result.get("pid").cloned().unwrap_or(Value::Null),
        "state": result
            .get("gateway_state")
            .cloned()
            .unwrap_or(Value::Null),
    }))
}

fn session_name() -> &'static str {
    if env("NIRI_SOCKET").is_some() {
        "niri"
    } else if env("HYPRLAND_INSTANCE_SIGNATURE").is_some() {
        "hyprland"
    } else {
        "other"
    }
}

fn status() -> Result<String, String> {
    let (mem_used, mem_total) = meminfo();
    let (disk_used, disk_total) = disk_usage();
    Ok(json!({
        "uptime_s": uptime_s(),
        "load1": load1(),
        "mem_used": mem_used,
        "mem_total": mem_total,
        "disk_used": disk_used,
        "disk_total": disk_total,
        "session": session_name(),
        "hermes_gateway": hermes_gateway(),
        "omp_running": omp_running(),
        "hermes_sessions": hermes_count().unwrap_or(0),
    })
    .to_string())
}

/// One op per call, on the control connection's own thread. No list is cached:
/// the panel re-reads on open and drops its arrays on close (AGENTS.md: nothing
/// stale stays resident).
pub fn dispatch(op: &str, raw: &str) -> Result<String, String> {
    let a = args(raw)?;
    match op {
        "status" => status(),
        "hermes.list" => hermes_list(&a),
        "hermes.delete" => hermes_delete(&a),
        "hermes.new" => hermes_new(&a),
        "hermes.open" => hermes_open(&a),
        "omp.list" => omp_list(&a),
        "omp.open" => omp_open(&a),
        "omp.new" => omp_new(&a),
        "omp.delete" => omp_delete(&a),
        other => Err(format!("unknown agents op {other}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn omp_header_reads_title_cwd_and_id() {
        let text = concat!(
            r#"{"type":"title","v":1,"title":"ARCH: Read the layout"}"#,
            "\n",
            r#"{"type":"session","id":"01a231fa-f870-7070-bce4-5ca3bfe511f5","cwd":"/home/me/project"}"#,
            "\n",
            r#"{"type":"message","message":{"role":"user","content":[{"type":"text","text":"hello"}]}}"#,
            "\n"
        );
        let header = parse_omp_header(text);
        assert_eq!(header.title.as_deref(), Some("ARCH: Read the layout"));
        assert_eq!(header.cwd.as_deref(), Some("/home/me/project"));
        assert_eq!(
            header.id.as_deref(),
            Some("01a231fa-f870-7070-bce4-5ca3bfe511f5")
        );
    }

    #[test]
    fn omp_header_falls_back_to_the_first_user_message() {
        let text = concat!(
            r#"{"type":"title","v":1,"title":""}"#,
            "\n",
            r#"{"type":"session","id":"abc","cwd":"/tmp"}"#,
            "\n",
            r#"{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"ignore me"}]}}"#,
            "\n",
            r#"{"type":"message","message":{"role":"user","content":[{"type":"text","text":"Fix the\npanel"}]}}"#,
            "\n"
        );
        let header = parse_omp_header(text);
        assert_eq!(header.title.as_deref(), Some("Fix the panel"));
        assert_eq!(header.cwd.as_deref(), Some("/tmp"));
    }

    #[test]
    fn hermes_title_prefers_display_name_then_first_user_message() {
        assert_eq!(
            hermes_title("Hussein", Some("something else")),
            "Hussein"
        );
        assert_eq!(hermes_title("", Some("  Build   the panel\nnow  ")), "Build the panel now");
        let long = "x".repeat(200);
        assert_eq!(hermes_title("", Some(&long)).chars().count(), 60);
        assert_eq!(hermes_title("  ", None), "");
    }

    #[test]
    fn omp_id_falls_back_to_the_filename() {
        assert_eq!(
            omp_id_from_filename("2026-12-01T09-18-32-234Z_01a230e6-0b2a.jsonl").as_deref(),
            Some("01a230e6-0b2a")
        );
        assert_eq!(omp_id_from_filename("no-underscore.jsonl"), None);
    }
}
