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
//!   mime.index                  -> {"rows":[{"mime","desc","exts","handlers","sysDefault"}],"defaults":{mime:id}}
//!   mime.setDefault  {mime,id}  -> {"defaults":{...}}
//!   mime.resetDefault {mime}    -> {"defaults":{...}}
//!
//! Every write answers with the defaults it just produced, so the caller never
//! re-reads the file.
//!
//! Env overrides (tests only): `QSNATIVE_MIME_DIR`, `QSNATIVE_MIME_APPS`
//! (colon-separated desktop-entry dirs), `QSNATIVE_MIMEAPPS`.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::PathBuf;

use serde_json::{json, Value};

/// Rows are capped per field so one pathological type cannot bloat the reply.
const MAX_EXTS: usize = 6;
const MAX_HANDLERS: usize = 24;
const DEFAULTS_HEADER: &str = "[Default Applications]";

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

/// Desktop-entry dirs in precedence order: a later dir never overrides an id
/// from an earlier one (same rule the glob walk had).
fn app_dirs() -> Vec<PathBuf> {
    if let Some(list) = env("QSNATIVE_MIME_APPS") {
        return list.split(':').filter(|p| !p.is_empty()).map(PathBuf::from).collect();
    }
    vec![
        PathBuf::from("/usr/share/applications"),
        home().join(".local/share/applications"),
        PathBuf::from("/var/lib/flatpak/exports/share/applications"),
        home().join(".local/share/flatpak/exports/share/applications"),
    ]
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

/// Universe = every line of `types` union every `MimeType=` declared by an
/// installed desktop entry (that is also how `x-scheme-handler/*` gets in).
fn index_rows() -> Value {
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

    // Caches in the same order as the entry dirs; a later one wins, so the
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
                sysdef.insert(key.to_string(), id.to_string());
            }
        }
    }

    let mut universe: BTreeSet<&str> = types.iter().map(String::as_str).collect();
    universe.extend(handlers.keys().map(String::as_str));

    let rows: Vec<Value> = universe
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
            json!({
                "mime": mime,
                "desc": desc,
                "exts": exts.get(*mime).map(|l| l.iter().take(MAX_EXTS).cloned().collect::<Vec<_>>()).unwrap_or_default(),
                "handlers": hand.into_iter().take(MAX_HANDLERS).collect::<Vec<_>>(),
                "sysDefault": sysdef.get(*mime).cloned().unwrap_or_default(),
            })
        })
        .collect();

    json!({ "rows": rows, "defaults": read_defaults() })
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
        "index" => Ok(index_rows().to_string()),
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

        let body = dispatch("index", "").unwrap();
        let v: Value = serde_json::from_str(&body).unwrap();
        let rows = v["rows"].as_array().unwrap();
        let plain = rows
            .iter()
            .find(|r| r["mime"] == "text/plain")
            .expect("text/plain indexed");
        assert_eq!(plain["desc"], "Plain  Text\twith tab");
        // `*.t*ar` is not a plain extension; `*.PNG` is lowercased.
        assert_eq!(plain["exts"], json!(["txt", "log"]));
        assert_eq!(plain["handlers"], json!(["fake.desktop"]));
        assert_eq!(plain["sysDefault"], "fake.desktop");
        let png = rows.iter().find(|r| r["mime"] == "image/png").unwrap();
        assert_eq!(png["desc"], "png"); // no xml => name from the subtype
        assert_eq!(png["exts"], json!(["png"]));
        assert_eq!(v["defaults"], json!({}));

        // set => file holds exactly one line for the type, section created.
        let out = dispatch("setDefault", r#"{"mime":"text/plain","id":"a.desktop"}"#).unwrap();
        assert_eq!(serde_json::from_str::<Value>(&out).unwrap()["defaults"]["text/plain"], "a.desktop");
        dispatch("setDefault", r#"{"mime":"text/plain","id":"b.desktop"}"#).unwrap();
        let file = fs::read_to_string(dir.join("mimeapps.list")).unwrap();
        assert_eq!(file, "[Default Applications]\ntext/plain=b.desktop;\n");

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
    }
}
