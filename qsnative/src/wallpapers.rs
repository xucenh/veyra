//! Wallpaper scan + thumbnail cache.
//!
//! The picker used to hold this whole scanner in one `sh -c` string inside QML:
//! a glob, an extension gate, `stat`, `sha1sum`, one `magick` per file and a
//! `printf "%s|%s"` row format the QML re-split on `|` (silently truncating any
//! path containing a pipe). Four forks per file, serial, and nothing rendered
//! until the last one exited.
//!
//! Now the producer of the cache and the cache key live in one language:
//! `magick` still makes the pixels (identical output, no libwebp build in CI),
//! but it is driven from a small worker pool, the cache key covers path + mtime
//! + size, and stale thumbs are pruned after every scan. Rows go out as JSON
//! (`{thumb, orig}`), sorted by file name.
//!
//! `wallpapers.scan` is answered on a WORKER thread by `control::serve`, so it
//! never stalls the connection that also carries `wallpaper.set`;
//! `wallpapers.cancel` (the panel closing) flips `CANCEL`, which every worker
//! checks between files. A cancelled scan answers `{"cancelled":true}` and the
//! caller drops it.

use serde_json::{json, Value};
use sha1::{Digest, Sha1};
use std::collections::HashSet;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Mutex;

const THUMB_W: u32 = 480;
const THUMB_H: u32 = 270;
const QUALITY: &str = "80";
const WORKERS: usize = 4;

static CANCEL: AtomicBool = AtomicBool::new(false);

fn home() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_default())
}

fn wall_dir() -> PathBuf {
    match env::var_os("QSNATIVE_WALLPAPER_DIR") {
        Some(v) => PathBuf::from(v),
        None => home().join("Pictures/Wallpaper"),
    }
}

fn cache_dir() -> PathBuf {
    match env::var_os("QSNATIVE_WALLPAPER_CACHE") {
        Some(v) => PathBuf::from(v),
        None => home().join(".cache/quickshell-wallpapers"),
    }
}

fn is_image(path: &Path) -> bool {
    let Some(ext) = path.extension().and_then(|e| e.to_str()) else {
        return false;
    };
    matches!(
        ext.to_ascii_lowercase().as_str(),
        "jpg" | "jpeg" | "png" | "webp" | "bmp"
    )
}

/// Cache key: the identity of the SOURCE file. Size is part of it because two
/// different images can share a path and a one-second mtime (a rewrite inside
/// the same second used to keep the old thumb forever).
fn cache_key(path: &Path, mtime: i64, size: u64) -> String {
    let mut h = Sha1::new();
    h.update(path.to_string_lossy().as_bytes());
    h.update(b"|");
    h.update(mtime.to_string().as_bytes());
    h.update(b"|");
    h.update(size.to_string().as_bytes());
    h.finalize().iter().map(|b| format!("{b:02x}")).collect()
}

fn stamp(path: &Path) -> (i64, u64) {
    let Ok(md) = fs::metadata(path) else {
        return (0, 0);
    };
    let mtime = md
        .modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    (mtime, md.len())
}

fn row_for(path: &Path, cache: &Path) -> Value {
    let (mtime, size) = stamp(path);
    let out = cache.join(format!("{}.webp", cache_key(path, mtime, size)));
    let cached = fs::metadata(&out).map(|m| m.len() > 0).unwrap_or(false);
    let mut thumb = out.to_string_lossy().to_string();
    if !cached {
        let made = Command::new("magick")
            .arg(path)
            .args([
                "-strip",
                "-thumbnail",
                &format!("{THUMB_W}x{THUMB_H}^"),
                "-gravity",
                "center",
                "-extent",
                &format!("{THUMB_W}x{THUMB_H}"),
                "-quality",
                QUALITY,
            ])
            .arg(&out)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        // No magick, an undecodable file: fall back to the original and let Qt
        // scale it (same contract as the old shell loop).
        if !made || fs::metadata(&out).map(|m| m.len() == 0).unwrap_or(true) {
            thumb = path.to_string_lossy().to_string();
        }
    }
    json!({ "thumb": thumb, "orig": path.to_string_lossy() })
}

/// Thumbs no scan referenced any more belong to deleted/replaced wallpapers.
/// Only files inside the cache dir and only `.webp` are touched.
fn prune(cache: &Path, rows: &[Value]) {
    let mut keep: HashSet<String> = HashSet::new();
    for row in rows {
        if let Some(name) = row["thumb"].as_str().and_then(|t| Path::new(t).file_name()) {
            keep.insert(name.to_string_lossy().to_string());
        }
    }
    let Ok(entries) = fs::read_dir(cache) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().map(|e| e == "webp").unwrap_or(false)
            && !keep.contains(&entry.file_name().to_string_lossy().to_string())
        {
            let _ = fs::remove_file(&path);
        }
    }
}

/// Blocks until every worker is done (or cancelled). Called on a worker thread
/// by `control::serve`, never on a client's read loop.
fn scan() -> String {
    // A cancel from the PREVIOUS close must not kill this scan.
    CANCEL.store(false, Ordering::SeqCst);
    let dir = wall_dir();
    let cache = cache_dir();
    let _ = fs::create_dir_all(&cache);

    let files: Vec<PathBuf> = match fs::read_dir(&dir) {
        Ok(entries) => {
            let mut v: Vec<PathBuf> = entries
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.is_file() && is_image(p))
                .collect();
            // Rows come out in file-name order, so the panel never sorts.
            v.sort();
            v
        }
        Err(e) => return json!({ "error": format!("read {}: {e}", dir.display()) }).to_string(),
    };

    let total = files.len();
    let results: Mutex<Vec<Option<Value>>> = Mutex::new(vec![None; total]);
    let next = AtomicUsize::new(0);
    let workers = WORKERS.min(total);
    std::thread::scope(|scope| {
        for _ in 0..workers {
            scope.spawn(|| loop {
                if CANCEL.load(Ordering::SeqCst) {
                    break;
                }
                let i = next.fetch_add(1, Ordering::SeqCst);
                if i >= total {
                    break;
                }
                let row = row_for(&files[i], &cache);
                if let Ok(mut out) = results.lock() {
                    out[i] = Some(row);
                }
            });
        }
    });

    if CANCEL.load(Ordering::SeqCst) {
        return json!({ "cancelled": true }).to_string();
    }
    let rows: Vec<Value> = results
        .into_inner()
        .unwrap_or_default()
        .into_iter()
        .flatten()
        .collect();
    prune(&cache, &rows);
    json!({ "rows": rows }).to_string()
}

pub fn dispatch(op: &str, _payload: &str) -> Result<String, String> {
    match op {
        "scan" => Ok(scan()),
        "cancel" => {
            CANCEL.store(true, Ordering::SeqCst);
            Ok(json!({ "ok": true }).to_string())
        }
        other => Err(format!("unknown wallpapers op {other:?}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // 1x1 transparent PNG: enough for magick to thumbnail.
    const PNG: &[u8] = &[
        0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44,
        0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1f,
        0x15, 0xc4, 0x89, 0x00, 0x00, 0x00, 0x0a, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00,
        0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
        0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
    ];

    #[test]
    fn scan_lists_images_sorts_and_reuses_the_cache() {
        let _guard = crate::store::TEST_LOCK
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let root = env::temp_dir().join(format!("qsnative-wall-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let (dir, cache) = (root.join("wall"), root.join("cache"));
        fs::create_dir_all(&dir).unwrap();
        for name in ["b.png", "a.png"] {
            fs::write(dir.join(name), PNG).unwrap();
        }
        fs::write(dir.join("notes.txt"), b"not an image").unwrap();
        env::set_var("QSNATIVE_WALLPAPER_DIR", &dir);
        env::set_var("QSNATIVE_WALLPAPER_CACHE", &cache);

        let first: Value = serde_json::from_str(&scan()).unwrap();
        let rows = first["rows"].as_array().unwrap();
        assert_eq!(rows.len(), 2, "txt must be filtered out");
        assert!(rows[0]["orig"].as_str().unwrap().ends_with("/a.png"));
        assert!(rows[1]["orig"].as_str().unwrap().ends_with("/b.png"));
        let thumb = rows[0]["thumb"].as_str().unwrap().to_string();

        // A stale thumb (its source is gone) is pruned by the next scan.
        let junk = cache.join("deadbeef.webp");
        fs::write(&junk, b"x").unwrap();
        let before = fs::metadata(&thumb).and_then(|m| m.modified()).ok();
        let second: Value = serde_json::from_str(&scan()).unwrap();
        assert_eq!(second["rows"].as_array().unwrap()[0]["thumb"], thumb.as_str());
        assert!(!junk.exists(), "unreferenced thumb must be pruned");
        if thumb.ends_with(".webp") {
            let after = fs::metadata(&thumb).and_then(|m| m.modified()).ok();
            assert_eq!(before, after, "cached thumb must not be regenerated");
        }

        // Cancel is an op of its own; the next scan resets the flag so a
        // cancel from a previous close cannot kill it.
        assert_eq!(
            serde_json::from_str::<Value>(&dispatch("cancel", "").unwrap()).unwrap()["ok"],
            true
        );
        assert_eq!(scan_after_cancel_works(), true);
        fn scan_after_cancel_works() -> bool {
            let again: Value = serde_json::from_str(&scan()).unwrap();
            again["rows"].as_array().map(|r| r.len()).unwrap_or(0) == 2
        }

        let _ = fs::remove_dir_all(&root);
    }
}
