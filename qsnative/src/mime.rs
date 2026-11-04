//! XDG MIME database index + `mimeapps.list` default-application writes.
//!
//! This was three inline Python programs stored in QML string arrays: one
//! forked with `python3 -c` (11 ms just to start) that walked ~1100 XML files
//! plus `globs2`, `*.desktop` and `mimeinfo.cache`, printed tab-delimited rows
//! for JS to re-split, and two more that patched `~/.config/mimeapps.list` on
//! every default-app change. Parsing and writing the same file now sit next to
//! each other in one language, so a write cannot format a file the reader
//! cannot parse.
//!
//! Wire (through `Store.rpc`, the shell's one request/response client):
//!   mime.query {request_id,query,group,limit}
//!       -> {"request_id","query","group","rows":[{"mime","group","desc","exts",
//!           "handlers","sysDefault","userDefault"}],"total","groups"}
//!   mime.setDefault  {mime,id}  -> {"defaults":{...}}
//!   mime.resetDefault {mime}    -> {"defaults":{...}}
//!   mime.release                -> {"released":true}
//!
//! The index, the token scorer and the ranking live here, next to the parser:
//! the shell asks `{query, group}` and renders the page it gets back. Every
//! write answers with the defaults it just produced, so the caller never
//! re-reads the file (and then re-queries for the refreshed page).
//!
//! Env overrides (tests only): `QSNATIVE_MIME_DIR`, `QSNATIVE_MIME_APPS`
//! (colon-separated desktop-entry dirs), `QSNATIVE_MIMEAPPS`.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::PathBuf;
use std::sync::{Arc, OnceLock, RwLock};

use serde_json::{json, Value};

/// Rows are capped per field so one pathological type cannot bloat the reply.
const MAX_EXTS: usize = 6;
const MAX_HANDLERS: usize = 24;
/// Default page for a search (the shell asks for the same number).
const ROW_LIMIT: usize = 400;
const DEFAULTS_HEADER: &str = "[Default Applications]";

/// Every group the filter knows, in chip order. Queried, never guessed: the
/// shell renders exactly this list.
const GROUPS: [&str; 9] = [
    "all",
    "text",
    "image",
    "audio",
    "video",
    "application",
    "font",
    "model",
    "other",
];

/// One MIME type, as the shell needs it. Handler ids stay ids: names and theme
/// icons are Quickshell's (icon bytes never travel over IPC).
pub struct Row {
    pub mime: String,
    pub desc: String,
    pub exts: Vec<String>,
    pub handlers: Vec<String>,
    pub sys_default: String,
}

pub struct Index {
    pub rows: Vec<Row>,
}

fn group_of(mime: &str) -> &'static str {
    match mime.split('/').next().unwrap_or("") {
        "text" => "text",
        "image" => "image",
        "audio" => "audio",
        "video" => "video",
        "application" => "application",
        "font" => "font",
        "model" => "model",
        _ => "other",
    }
}

fn env(var: &str) -> Option<String> {
    std::env::var(var).ok().filter(|v| !v.is_empty())
}

fn mime_dir() -> PathBuf {
    env("QSNATIVE_MIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/usr/share/mime"))
}

fn home() -> PathBuf {
    env("HOME").map(PathBuf::from).unwrap_or_default()
}

/// Desktop-entry dirs in precedence order: the first dir owns an id.
///
/// Delegates to the app index's XDG list (`$XDG_DATA_HOME` first, then every
/// `$XDG_DATA_DIRS` entry, then the flatpak exports). The hardcoded list this
/// used to be only knew `/usr/share` and `~/.local/share`, so any app installed
/// into `/usr/local/share/applications` was missing from every handler list.
fn app_dirs() -> Vec<PathBuf> {
    if let Some(list) = env("QSNATIVE_MIME_APPS") {
        return list.split(':').filter(|p| !p.is_empty()).map(PathBuf::from).collect();
    }
    crate::desktop::dirs()
}

fn mimeapps_path() -> PathBuf {
    env("QSNATIVE_MIMEAPPS")
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".config/mimeapps.list"))
}

/// Decodes a file lossily: desktop entries and mime XML are not guaranteed to be
/// UTF-8 and a single bad byte must not hide the rest of the file.
fn read_lossy(path: &PathBuf) -> Option<String> {
    fs::read(path).ok().map(|b| String::from_utf8_lossy(&b).into_owned())
}

// ── index ───────────────────────────────────────────────────────────────────

// ── index lifecycle ────────────────────────────────────────────────────────
//
// Built on the first query, dropped by `mime.release` (the shell calls it when
// the settings window hides). Only the control connection touches this, so
// there is no generation dance: one thread, one writer.

fn slot() -> &'static RwLock<Option<Arc<Index>>> {
    static SLOT: OnceLock<RwLock<Option<Arc<Index>>>> = OnceLock::new();
    SLOT.get_or_init(|| RwLock::new(None))
}

fn current() -> Option<Arc<Index>> {
    slot().read().unwrap_or_else(|e| e.into_inner()).as_ref().cloned()
}

fn ensure() -> Arc<Index> {
    if let Some(idx) = current() {
        return idx;
    }
    let built = Arc::new(build());
    *slot().write().unwrap_or_else(|e| e.into_inner()) = Some(built.clone());
    built
}

fn release() {
    *slot().write().unwrap_or_else(|e| e.into_inner()) = None;
}

/// Universe = every line of `types` union every `MimeType=` declared by an
/// installed desktop entry (that is also how `x-scheme-handler/*` gets in).
fn build() -> Index {
    let dir = mime_dir();

    let mut types: BTreeSet<String> = BTreeSet::new();
    if let Some(text) = read_lossy(&dir.join("types")) {
        for line in text.lines() {
            let line = line.trim();
            if line.contains('/') {
                types.insert(line.to_string());
            }
        }
    }

    // `weight:mime:pattern`; only `*.ext` globs are interesting (they are what
    // the row shows), and a pattern with another `*` or a path is skipped.
    let mut exts: BTreeMap<String, Vec<String>> = BTreeMap::new();
    if let Some(text) = read_lossy(&dir.join("globs2")) {
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let parts: Vec<&str> = line.splitn(3, ':').collect();
            if parts.len() < 3 {
                continue;
            }
            let (mime, pattern) = (parts[1], parts[2]);
            let Some(ext) = pattern.strip_prefix("*.") else {
                continue;
            };
            if ext.contains('*') || pattern.contains('/') || ext.is_empty() {
                continue;
            }
            let ext = ext.to_lowercase();
            let list = exts.entry(mime.to_string()).or_default();
            if !list.contains(&ext) {
                list.push(ext);
            }
        }
    }

    let dirs = app_dirs();
    let mut handlers: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let mut seen: BTreeSet<String> = BTreeSet::new();
    for dir in &dirs {
        let Ok(read) = fs::read_dir(dir) else {
            continue;
        };
        for entry in read.flatten() {
            let path = entry.path();
            if path.extension().and_then(|e| e.to_str()) != Some("desktop") {
                continue;
            }
            let Some(id) = path.file_name().and_then(|n| n.to_str()).map(str::to_string) else {
                continue;
            };
            if !seen.insert(id.clone()) {
                continue;
            }
            let Some(text) = read_lossy(&path) else {
                continue;
            };
            for line in text.lines() {
                let Some(rest) = line.strip_prefix("MimeType=") else {
                    continue;
                };
                for mime in rest.trim().trim_end_matches(';').split(';') {
                    let mime = mime.trim();
                    if !mime.is_empty() {
                        handlers.entry(mime.to_string()).or_default().push(id.clone());
                    }
                }
                // Only the first MimeType= line counts (`break` in the script).
                break;
            }
        }
    }

    // Caches in the same order as the entry dirs: the first one wins, so the
    // user's cache overrides the system one.
    let mut sysdef: BTreeMap<String, String> = BTreeMap::new();
    for cache in dirs.iter().map(|d| d.join("mimeinfo.cache")) {
        let Some(text) = read_lossy(&cache) else {
            continue;
        };
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('[') {
                continue;
            }
            let Some((key, value)) = line.split_once('=') else {
                continue;
            };
            let first = value.split(';').find(|s| !s.is_empty());
            if let (true, Some(id)) = (!key.is_empty(), first) {
                sysdef.entry(key.to_string()).or_insert_with(|| id.to_string());
            }
        }
    }

    let mut universe: BTreeSet<&str> = types.iter().map(String::as_str).collect();
    universe.extend(handlers.keys().map(String::as_str));

    let rows: Vec<Row> = universe
        .iter()
        .map(|mime| {
            let desc = comment(&dir, mime).unwrap_or_else(|| {
                mime.split('/')
                    .nth(1)
                    .unwrap_or(mime)
                    .replace(['-', '_'], " ")
            });
            let mut hand = handlers.get(*mime).cloned().unwrap_or_default();
            hand.sort();
            hand.dedup();
            Row {
                mime: mime.to_string(),
                desc,
                exts: exts
                    .get(*mime)
                    .map(|l| l.iter().take(MAX_EXTS).cloned().collect())
                    .unwrap_or_default(),
                handlers: hand.into_iter().take(MAX_HANDLERS).collect(),
                sys_default: sysdef.get(*mime).cloned().unwrap_or_default(),
            }
        })
        .collect();

    Index { rows }
}

/// First `<comment>` of `<mime_dir>/<top>/<sub>.xml` — the plain-English name.
/// Scanned by hand instead of pulling in an XML parser: the file is one element
/// deep and a full parse of 1100 documents costs more than it explains.
fn comment(dir: &PathBuf, mime: &str) -> Option<String> {
    let (top, sub) = mime.split_once('/')?;
    let text = read_lossy(&dir.join(top).join(format!("{sub}.xml")))?;
    let start = text.find("<comment>")? + "<comment>".len();
    let end = text[start..].find("</comment>")? + start;
    Some(text[start..end].trim().to_string())
}

// ── user defaults ───────────────────────────────────────────────────────────

fn read_defaults() -> BTreeMap<String, String> {
    let mut map = BTreeMap::new();
    let Some(text) = read_lossy(&mimeapps_path()) else {
        return map;
    };
    let mut in_defaults = false;
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() {
            continue;
        }
        if line.starts_with('[') {
            in_defaults = line == DEFAULTS_HEADER;
            continue;
        }
        if !in_defaults || line.starts_with('#') {
            continue;
        }
        let Some((key, value)) = line.split_once('=') else {
            continue;
        };
        let key = key.trim();
        let first = value.split(';').map(str::trim).find(|s| !s.is_empty());
        if !key.is_empty() {
            if let Some(id) = first {
                map.insert(key.to_string(), id.to_string());
            }
        }
    }
    map
}

/// Guards a value that is written back into a key=value line: a newline would
/// split the line, `=`/`;`/`/` would change its meaning.
fn valid_id(id: &str) -> bool {
    !id.is_empty()
        && id.ends_with(".desktop")
        && !id.contains(['=', ';', '/', '\n', '\r'])
}

fn lines_of(path: &PathBuf) -> Vec<String> {
    let text = read_lossy(path).unwrap_or_default();
    let mut lines: Vec<String> = text.split('\n').map(str::to_string).collect();
    if lines.last().is_some_and(|l| l.is_empty()) {
        lines.pop();
    }
    lines
}

fn write_lines(path: &PathBuf, lines: &[String]) -> Result<(), String> {
    let mut body = lines.join("\n");
    if !body.is_empty() {
        body.push('\n');
    }
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    fs::write(path, body).map_err(|e| format!("write {}: {e}", path.display()))
}

/// Replaces (or appends) the `mime=id;` line inside `[Default Applications]`,
/// leaving every other line, comment and section exactly where it was.
fn set_default(mime: &str, id: &str) -> Result<(), String> {
    if mime.is_empty() || !mime.contains('/') {
        return Err(format!("bad mime type {mime:?}"));
    }
    // Anything that could split or reshape the `key=value` line is refused
    // (space and control characters included).
    if !mime.chars().all(|c| c > ' ' && c != '=' && c != ';') {
        return Err(format!("bad mime type {mime:?}"));
    }
    if !valid_id(id) {
        return Err(format!("bad desktop id {id:?}"));
    }
    let path = mimeapps_path();
    let value = format!("{mime}={id};");
    let mut out: Vec<String> = Vec::new();
    let mut section = String::new();
    let mut header_at: Option<usize> = None;
    let mut done = false;
    for line in lines_of(&path) {
        let s = line.trim();
        if s.starts_with('[') && s.ends_with(']') {
            section = s.to_string();
            if section == DEFAULTS_HEADER && header_at.is_none() {
                header_at = Some(out.len());
            }
            out.push(line);
            continue;
        }
        if section == DEFAULTS_HEADER && s.starts_with(&format!("{mime}=")) {
            if !done {
                out.push(value.clone());
                done = true;
            }
            continue;
        }
        out.push(line);
    }
    if !done {
        match header_at {
            None => {
                if !out.is_empty() {
                    out.push(String::new());
                }
                out.push(DEFAULTS_HEADER.to_string());
                out.push(value);
            }
            Some(at) => out.insert(at + 1, value),
        }
    }
    write_lines(&path, &out)
}

/// Drops the type's line from `[Default Applications]` (what `xdg-mime` cannot
/// express), leaving the section header itself in place.
fn reset_default(mime: &str) -> Result<(), String> {
    if mime.is_empty() || !mime.contains('/') {
        return Err(format!("bad mime type {mime:?}"));
    }
    let path = mimeapps_path();
    let prefix = format!("{mime}=");
    let mut in_defaults = false;
    let mut out: Vec<String> = Vec::new();
    for line in lines_of(&path) {
        let s = line.trim();
        if s.starts_with('[') {
            in_defaults = s == DEFAULTS_HEADER;
            out.push(line);
            continue;
        }
        if in_defaults && s.starts_with(&prefix) {
            continue;
        }
        out.push(line);
    }
    write_lines(&path, &out)
}

// ── ranking ─────────────────────────────────────────────────────────────────
//
// Pure: no filesystem, no environment, no lock. `name_of` resolves a desktop id
// to a display name (the last-resort tier), injected so the scorer is testable
// without an application index.

fn exts_any(row: &Row, f: impl Fn(&str) -> bool) -> bool {
    row.exts.iter().any(|x| f(&x.to_lowercase()))
}

/// One token, best-field-wins; `None` when it matches nothing.
///
/// An exact extension (`txt`) or MIME subtype (`csv` = text/csv) outranks every
/// substring hit, so the obvious type floats above alphabetical neighbours like
/// `application/x-extension-txt`. Description word-prefix beats an inner
/// substring; the current default app's name is the last resort.
fn one(
    row: &Row,
    t: &str,
    defaults: &BTreeMap<String, String>,
    name_of: &dyn Fn(&str) -> String,
) -> Option<u32> {
    let mime = row.mime.to_lowercase();
    let sub = mime.split_once('/').map(|s| s.1).unwrap_or(mime.as_str());
    if exts_any(row, |x| x == t) || mime == t || sub == t {
        return Some(0);
    }
    if exts_any(row, |x| x.starts_with(t)) {
        return Some(10);
    }
    if mime.starts_with(t) || sub.starts_with(t) {
        return Some(11);
    }
    if exts_any(row, |x| x.contains(t)) {
        return Some(20);
    }
    if mime.contains(t) {
        return Some(21);
    }
    let desc = row.desc.to_lowercase();
    let words = desc.split(|c: char| !c.is_ascii_alphanumeric());
    if words.into_iter().any(|w| !w.is_empty() && w.starts_with(t)) {
        return Some(30);
    }
    if desc.contains(t) {
        return Some(40);
    }
    let effective = defaults
        .get(&row.mime)
        .filter(|v| !v.is_empty())
        .unwrap_or(&row.sys_default);
    if !effective.is_empty() && name_of(effective).to_lowercase().contains(t) {
        return Some(50);
    }
    None
}

/// AND over tokens: a token that matches nothing rejects the row.
fn score(
    row: &Row,
    tokens: &[String],
    defaults: &BTreeMap<String, String>,
    name_of: &dyn Fn(&str) -> String,
) -> Option<u32> {
    let mut total = 0u32;
    for t in tokens {
        total += one(row, t, defaults, name_of)?;
    }
    Some(total)
}

/// Every matching row, best first, capped at `limit` — except a browse (no
/// tokens), which stays uncapped so no type is unreachable. `total` is the
/// honest match count either way.
pub fn rank<'a>(
    rows: &'a [Row],
    text: &str,
    group: &str,
    limit: usize,
    defaults: &BTreeMap<String, String>,
    name_of: &dyn Fn(&str) -> String,
) -> (Vec<&'a Row>, usize) {
    let tokens: Vec<String> = text.split_whitespace().map(str::to_lowercase).collect();
    let mut hits: Vec<(u32, &Row)> = Vec::new();
    for row in rows {
        if group != "all" && group_of(&row.mime) != group {
            continue;
        }
        if let Some(s) = score(row, &tokens, defaults, name_of) {
            hits.push((s, row));
        }
    }
    // Score, then more handlers first, then mime — the order the JS filter had.
    hits.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then_with(|| b.1.handlers.len().cmp(&a.1.handlers.len()))
            .then_with(|| a.1.mime.cmp(&b.1.mime))
    });
    let total = hits.len();
    let cap = if tokens.is_empty() { total } else { limit.min(total) };
    (hits.into_iter().take(cap).map(|h| h.1).collect(), total)
}

/// Display name for a handler id: the desktop index when it knows the app,
/// else the id without `.desktop` (what the shell showed before).
pub fn app_name(id: &str) -> String {
    let name = crate::desktop::app_name(id);
    if !name.is_empty() {
        return name;
    }
    id.strip_suffix(".desktop").unwrap_or(id).to_string()
}

fn row_json(row: &Row, defaults: &BTreeMap<String, String>) -> Value {
    json!({
        "mime": row.mime,
        "group": group_of(&row.mime),
        "desc": row.desc,
        "exts": row.exts,
        "handlers": row.handlers,
        "sysDefault": row.sys_default,
        "userDefault": defaults.get(&row.mime).cloned().unwrap_or_default(),
    })
}

// ── wire ────────────────────────────────────────────────────────────────────

fn text(args: &Value, key: &str) -> String {
    args.get(key).and_then(Value::as_str).unwrap_or_default().to_string()
}

fn defaults_json() -> String {
    json!({ "defaults": read_defaults() }).to_string()
}

/// One op per call, on the control connection's own thread (the index reads
/// ~1100 files: it must never sit on the store's writer thread).
pub fn dispatch(op: &str, args: &str) -> Result<String, String> {
    let a: Value = if args.trim().is_empty() {
        json!({})
    } else {
        serde_json::from_str(args).map_err(|e| format!("bad args: {e}"))?
    };
    match op {
        "query" => {
            let request_id = a["request_id"].as_i64().unwrap_or(0);
            let query = text(&a, "query");
            let group = match text(&a, "group") {
                g if g.is_empty() => "all".to_string(),
                g => g,
            };
            let limit = a["limit"]
                .as_u64()
                .map(|v| (v as usize).clamp(1, 1000))
                .unwrap_or(ROW_LIMIT);
            let index = ensure();
            let defaults = read_defaults();
            let name_of = |id: &str| app_name(id);
            // Rank outside any lock: the index snapshot is an Arc.
            let (rows, total) = rank(&index.rows, &query, &group, limit, &defaults, &name_of);
            let page: Vec<Value> = rows.iter().map(|r| row_json(r, &defaults)).collect();
            Ok(json!({
                "request_id": request_id,
                "query": query,
                "group": group,
                "rows": page,
                "total": total,
                "groups": GROUPS,
            })
            .to_string())
        }
        // Drops the index (the settings window closed): the ~1100-row snapshot
        // must not outlive the panel that shows it.
        "release" => {
            release();
            Ok(json!({ "released": true }).to_string())
        }
        "setDefault" => {
            set_default(&text(&a, "mime"), &text(&a, "id"))?;
            Ok(defaults_json())
        }
        "resetDefault" => {
            reset_default(&text(&a, "mime"))?;
            Ok(defaults_json())
        }
        other => Err(format!("unknown mime op {other}")),
    }
}

/// Hidden one-shot mode: `qsnative mime-bench` — cold build cost, index size
/// and query latency, so the lazy-build + release choice is measured rather
/// than argued.
pub fn bench() -> Result<(), String> {
    let t0 = std::time::Instant::now();
    let index = build();
    let build_ms = t0.elapsed().as_secs_f64() * 1000.0;
    let defaults = read_defaults();
    let name_of = |id: &str| app_name(id);
    let mut times: Vec<f64> = Vec::with_capacity(1000);
    let mut hits = 0;
    for _ in 0..1000 {
        let t = std::time::Instant::now();
        hits = rank(&index.rows, "png", "all", ROW_LIMIT, &defaults, &name_of).0.len();
        times.push(t.elapsed().as_secs_f64() * 1000.0);
    }
    times.sort_by(f64::total_cmp);
    let pick = |p: f64| times[((times.len() - 1) as f64 * p) as usize];
    let bytes: usize = index
        .rows
        .iter()
        .map(|r| {
            std::mem::size_of::<Row>()
                + r.mime.len()
                + r.desc.len()
                + r.sys_default.len()
                + r.exts.iter().map(String::len).sum::<usize>()
                + r.handlers.iter().map(String::len).sum::<usize>()
        })
        .sum();
    println!("rows        {}", index.rows.len());
    println!("build       {build_ms:.2} ms (cold)");
    println!("index       {:.1} KiB (struct + strings, estimate)", bytes as f64 / 1024.0);
    println!(
        "query       p50 {:.3} ms · p95 {:.3} ms · {hits} rows · 1000 runs",
        pick(0.50),
        pick(0.95)
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture(dir: &PathBuf) {
        let mime = dir.join("mime");
        fs::create_dir_all(mime.join("text")).unwrap();
        fs::create_dir_all(dir.join("apps")).unwrap();
        fs::write(mime.join("types"), "text/plain\nimage/png\nnot a type\n").unwrap();
        fs::write(
            mime.join("globs2"),
            "# comment\n50:text/plain:*.txt\n50:text/plain:*.log\n50:text/plain:*.t*ar\n60:image/png:*.PNG\n",
        )
        .unwrap();
        fs::write(
            mime.join("text/plain.xml"),
            "<mime-type><comment>Plain  Text\twith tab</comment></mime-type>\n",
        )
        .unwrap();
        fs::write(
            dir.join("apps/fake.desktop"),
            "[Desktop Entry]\nMimeType=text/plain;image/png;\n",
        )
        .unwrap();
        fs::write(
            dir.join("apps/mimeinfo.cache"),
            "[MIME Cache]\ntext/plain=fake.desktop;\n",
        )
        .unwrap();
        std::env::set_var("QSNATIVE_MIME_DIR", &mime);
        std::env::set_var("QSNATIVE_MIME_APPS", dir.join("apps"));
        std::env::set_var("QSNATIVE_MIMEAPPS", dir.join("mimeapps.list"));
    }

    #[test]
    fn index_and_default_writes() {
        let _guard = crate::store::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("qsnative-mime-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fixture(&dir);

        let body = dispatch("query", r#"{"request_id":7,"query":"","group":"all"}"#).unwrap();
        let v: Value = serde_json::from_str(&body).unwrap();
        assert_eq!(v["request_id"], 7);
        let rows = v["rows"].as_array().unwrap();
        let plain = rows
            .iter()
            .find(|r| r["mime"] == "text/plain")
            .expect("text/plain indexed");
        assert_eq!(plain["desc"], "Plain  Text\twith tab");
        assert_eq!(plain["group"], "text");
        // `*.t*ar` is not a plain extension; `*.PNG` is lowercased.
        assert_eq!(plain["exts"], json!(["txt", "log"]));
        assert_eq!(plain["handlers"], json!(["fake.desktop"]));
        assert_eq!(plain["sysDefault"], "fake.desktop");
        assert_eq!(plain["userDefault"], "");
        let png = rows.iter().find(|r| r["mime"] == "image/png").unwrap();
        assert_eq!(png["desc"], "png"); // no xml => name from the subtype
        assert_eq!(png["exts"], json!(["png"]));
        assert_eq!(v["total"], 2);
        assert_eq!(v["groups"], json!(GROUPS));

        // Group filter and search both go through the same op.
        let body = dispatch("query", r#"{"query":"","group":"text"}"#).unwrap();
        let v: Value = serde_json::from_str(&body).unwrap();
        assert_eq!(v["total"], 1);
        assert_eq!(v["rows"][0]["mime"], "text/plain");
        let body = dispatch("query", r#"{"query":"txt"}"#).unwrap();
        let v: Value = serde_json::from_str(&body).unwrap();
        assert_eq!(v["total"], 1);
        assert_eq!(v["rows"][0]["mime"], "text/plain");

        // set => file holds exactly one line for the type, section created.
        let out = dispatch("setDefault", r#"{"mime":"text/plain","id":"a.desktop"}"#).unwrap();
        assert_eq!(serde_json::from_str::<Value>(&out).unwrap()["defaults"]["text/plain"], "a.desktop");
        dispatch("setDefault", r#"{"mime":"text/plain","id":"b.desktop"}"#).unwrap();
        let file = fs::read_to_string(dir.join("mimeapps.list")).unwrap();
        assert_eq!(file, "[Default Applications]\ntext/plain=b.desktop;\n");

        // The refreshed page carries the user default next to the system one.
        let body = dispatch("query", r#"{"query":"txt"}"#).unwrap();
        let v: Value = serde_json::from_str(&body).unwrap();
        assert_eq!(v["rows"][0]["userDefault"], "b.desktop");

        // A junk id is refused and the file is untouched (the value is written
        // into a key=value line, so `;`, `/` and newlines must never get in).
        assert!(dispatch("setDefault", r#"{"mime":"text/plain","id":"a;b.desktop"}"#).is_err());
        assert_eq!(fs::read_to_string(dir.join("mimeapps.list")).unwrap(), file);

        // reset drops the line and keeps the header.
        let out = dispatch("resetDefault", r#"{"mime":"text/plain"}"#).unwrap();
        assert_eq!(serde_json::from_str::<Value>(&out).unwrap()["defaults"], json!({}));
        assert_eq!(
            fs::read_to_string(dir.join("mimeapps.list")).unwrap(),
            "[Default Applications]\n"
        );

        // release drops the cache; the next query rebuilds it from disk.
        dispatch("release", "").unwrap();
        assert!(current().is_none());
        let body = dispatch("query", r#"{"query":"png"}"#).unwrap();
        let v: Value = serde_json::from_str(&body).unwrap();
        assert_eq!(v["rows"][0]["mime"], "image/png");
    }

    fn row(mime: &str, desc: &str, exts: &[&str], handlers: &[&str]) -> Row {
        Row {
            mime: mime.into(),
            desc: desc.into(),
            exts: exts.iter().map(|s| s.to_string()).collect(),
            handlers: handlers.iter().map(|s| s.to_string()).collect(),
            sys_default: String::new(),
        }
    }

    #[test]
    fn app_dirs_follow_xdg() {
        let _guard = crate::store::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        std::env::remove_var("QSNATIVE_MIME_APPS");
        std::env::set_var("XDG_DATA_HOME", "/tmp/xdg-home");
        std::env::set_var("XDG_DATA_DIRS", "/opt/one:/opt/two");
        let dirs = app_dirs();
        assert_eq!(dirs[0], PathBuf::from("/tmp/xdg-home/applications"));
        assert_eq!(dirs[1], PathBuf::from("/opt/one/applications"));
        assert_eq!(dirs[2], PathBuf::from("/opt/two/applications"));
        std::env::remove_var("XDG_DATA_DIRS");
        std::env::remove_var("XDG_DATA_HOME");
    }

    #[test]
    fn score_tiers_and_order() {
        let mut plain = row("text/plain", "Plain Text", &["txt", "text"], &["a.desktop"]);
        plain.sys_default = "gedit.desktop".into();
        let rows = vec![
            row("application/x-extension-txt", "Extension txt", &[], &["z.desktop"]),
            plain,
            row("text/csv", "Comma separated values", &["csv"], &["b.desktop", "c.desktop"]),
            row("image/png", "PNG image", &["png"], &[]),
        ];
        let none = BTreeMap::new();
        let no_apps = |_: &str| String::new();
        let rank_ids = |text: &str, group: &str, limit: usize| {
            let (hits, total) = rank(&rows, text, group, limit, &none, &no_apps);
            (hits.iter().map(|r| r.mime.clone()).collect::<Vec<_>>(), total)
        };

        // Exact extension outranks a substring hit on a longer mime.
        assert_eq!(rank_ids("txt", "all", 10).0, vec!["text/plain", "application/x-extension-txt"]);
        // Subtype match, AND over tokens, reject on a missing token.
        assert_eq!(rank_ids("csv", "all", 10).0, vec!["text/csv"]);
        assert_eq!(rank_ids("plain text", "all", 10).0, vec!["text/plain"]);
        assert_eq!(rank_ids("plain png", "all", 10).1, 0);
        // Group filter + browse cap.
        assert_eq!(rank_ids("", "image", 10).0, vec!["image/png"]);
        // Browse is uncapped (no type unreachable); a search is capped at `limit`.
        assert_eq!(rank_ids("", "all", 2).0.len(), 4);
        assert_eq!(rank_ids("p", "all", 1).0.len(), 1);
        assert_eq!(rank_ids("p", "all", 1).1, 4);

        // Last tier: the default app's name, resolved through `name_of`.
        let apps = |id: &str| if id.starts_with("gedit") { "Text Editor".to_string() } else { String::new() };
        let (hits, _) = rank(&rows, "editor", "all", 10, &none, &apps);
        assert_eq!(hits[0].mime, "text/plain");
        // And a user default overrides the system one for that tier.
        let mut user = BTreeMap::new();
        user.insert("text/plain".to_string(), "zzz.desktop".to_string());
        let (hits, _) = rank(&rows, "editor", "all", 10, &user, &apps);
        assert_eq!(hits.len(), 0);
    }
}
