//! `matugen.colors`: path, parser and the ONE watcher of that file.
//!
//! The watch is `watch::file_changed` (inotify, kernel event), not a poll:
//! matugen finishes writing and the palette is pushed on the same tick. The
//! daemon owns it; the shell's `FileView` reads the file once at boot for its
//! first frame and otherwise only consumes `colors\t<json>` pushes from here.

use std::env;
use std::fs;
use std::path::PathBuf;

use serde_json::{Map, Value};

const REL: &str = ".config/quickshell/matugen.colors";

pub fn path() -> PathBuf {
    if let Ok(p) = env::var("QSNATIVE_COLORS") {
        return PathBuf::from(p);
    }
    crate::home().join(REL)
}

/// `role: #hex` lines -> JSON object. `None` when nothing parses (missing file,
/// or matugen caught mid-write): a caller must never replace a good palette
/// with an empty one.
pub fn read_json() -> Option<String> {
    let text = fs::read_to_string(path()).ok()?;
    let mut map = Map::new();
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let Some((key, value)) = line.split_once(':') else {
            continue;
        };
        let (key, value) = (key.trim(), value.trim());
        if key.is_empty() || value.is_empty() {
            continue;
        }
        map.insert(key.to_string(), Value::String(value.to_string()));
    }
    if map.is_empty() {
        return None;
    }
    Some(Value::Object(map).to_string())
}

/// Block for the lifetime of the process, calling `on_change` with the new
/// palette JSON whenever matugen rewrites the file. The inotify watch itself
/// lives in `watch::file_changed` (shared with settings.json); a re-read that
/// does not parse (matugen caught mid-write) is dropped, so a good palette is
/// never replaced by an empty one.
pub fn watch(mut on_change: impl FnMut(&str)) {
    crate::watch::file_changed(path(), move |_| {
        if let Some(json) = read_json() {
            on_change(&json);
        }
    });
}
