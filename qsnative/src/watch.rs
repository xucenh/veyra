//! The ONE file watcher: inotify on the containing DIRECTORY.
//!
//! Watches the directory, not the file: both writers here (`settings::write`,
//! matugen) replace the file by temp+rename, which leaves a watch on the old
//! inode dead. Events are filtered by file name, so unrelated files in the same
//! folder are ignored, and the content is compared before every callback so a
//! touch that changes nothing costs no message.
//!
//! A kernel event, never a poll: a change is visible on the same tick.

use std::fs;
use std::path::{Path, PathBuf};
use std::thread;
use std::time::Duration;

use inotify::{Inotify, WatchMask};

/// Wait before reading after an event: enough for a truncate+write to finish,
/// far below one frame.
const SETTLE: Duration = Duration::from_millis(5);

/// Block for the lifetime of the process, calling `on_change` once per burst of
/// `.desktop` changes in any of `dirs` (inotify on all of them, one instance).
///
/// `debounce` is a quiet window, not a poll: an install writes several files and
/// must collapse into ONE rebuild. Missing directories are skipped, and a
/// directory that disappears simply stops producing events.
pub fn dir_changed(dirs: Vec<PathBuf>, debounce: Duration, mut on_change: impl FnMut()) {
    let mask = WatchMask::MODIFY
        | WatchMask::CLOSE_WRITE
        | WatchMask::CREATE
        | WatchMask::MOVED_TO
        | WatchMask::DELETE;
    let mut buf = [0u8; 8192];
    loop {
        let Ok(mut notifier) = Inotify::init() else {
            thread::sleep(Duration::from_secs(1));
            continue;
        };
        let mut armed = 0;
        for dir in &dirs {
            if notifier.watches().add(dir, mask).is_ok() {
                armed += 1;
            }
        }
        if armed == 0 {
            // No application directory exists (yet). Retry later, never hot.
            thread::sleep(Duration::from_secs(1));
            continue;
        }
        while let Ok(events) = notifier.read_events_blocking(&mut buf) {
            let hit = events.into_iter().any(|event| {
                event
                    .name
                    .as_deref()
                    .and_then(|n| n.to_str())
                    .map(|n| n.ends_with(".desktop"))
                    .unwrap_or(false)
            });
            if !hit {
                continue;
            }
            thread::sleep(debounce);
            // Drain the rest of the burst so one install = one rebuild.
            loop {
                match notifier.read_events(&mut buf) {
                    Ok(events) => {
                        if events.into_iter().count() == 0 {
                            break;
                        }
                    }
                    Err(_) => break,
                }
            }
            on_change();
        }
        thread::sleep(Duration::from_millis(200));
    }
}

/// Block for the lifetime of the process, calling `on_text` with the trimmed
/// file content whenever `path` changes.
pub fn file_changed(path: PathBuf, mut on_text: impl FnMut(&str)) {
    let name = path
        .file_name()
        .map(|n| n.to_os_string())
        .unwrap_or_default();
    let dir = path
        .parent()
        .map(Path::to_path_buf)
        .unwrap_or_else(|| PathBuf::from("."));
    let file_name = Some(name.as_os_str());
    let read = |p: &PathBuf| {
        fs::read_to_string(p)
            .ok()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
    };
    let mut last = read(&path);

    loop {
        let mask = WatchMask::MODIFY
            | WatchMask::CLOSE_WRITE
            | WatchMask::CREATE
            | WatchMask::MOVED_TO
            | WatchMask::DELETE_SELF
            | WatchMask::MOVE_SELF;
        let Ok(mut notifier) = Inotify::init() else {
            thread::sleep(Duration::from_secs(1));
            continue;
        };
        if notifier.watches().add(&dir, mask).is_err() {
            thread::sleep(Duration::from_secs(1));
            continue;
        }
        // Anything written between the last read and this watch being armed is
        // invisible to inotify, so re-check once on (re)arm.
        let now = read(&path);
        if now.is_some() && now != last {
            last = now.clone();
            on_text(now.as_deref().unwrap_or(""));
        }
        let mut buf = [0u8; 4096];
        while let Ok(events) = notifier.read_events_blocking(&mut buf) {
            if !events
                .into_iter()
                .any(|event| event.name.as_deref() == file_name)
            {
                continue;
            }
            thread::sleep(SETTLE);
            let mut found = None;
            for _ in 0..4 {
                if let Some(text) = read(&path) {
                    found = Some(text);
                    break;
                }
                thread::sleep(SETTLE);
            }
            let Some(text) = found else { continue };
            if last.as_deref() == Some(text.as_str()) {
                continue;
            }
            last = Some(text.clone());
            on_text(&text);
        }
        // The watched directory itself went away; re-arm from the top.
        thread::sleep(Duration::from_millis(200));
    }
}
