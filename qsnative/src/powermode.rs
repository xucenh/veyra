//! `~/.cache/power-mode`: the active power mode as plain text
//! (`power-saver|balanced|performance`), for anything outside the shell that
//! wants to read it without talking to us (scripts, compositor hooks).
//!
//! The SHELL is the only writer: `PowerMode.qml` sends `power.set` on every
//! mode change and once at `Startup.warm`, so the file always matches the
//! panel. Nothing watches it back into the shell on purpose — p-p-d is the
//! boot source of truth, a second observer would just fight it.

use std::env;
use std::fs;
use std::path::{Path, PathBuf};

const MODES: [&str; 3] = ["power-saver", "balanced", "performance"];

pub fn path() -> PathBuf {
    if let Ok(p) = env::var("QSNATIVE_POWER_MODE") {
        return PathBuf::from(p);
    }
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/root".into())).join(".cache/power-mode")
}

fn write_at(path: &Path, mode: &str) -> Result<(), String> {
    let mode = mode.trim();
    if !MODES.contains(&mode) {
        return Err(format!("power-mode: unknown mode {mode:?}"));
    }
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("mkdir {}: {e}", dir.display()))?;
    }
    fs::write(path, mode).map_err(|e| format!("write {}: {e}", path.display()))
}

pub fn set(mode: &str) -> Result<(), String> {
    write_at(&path(), mode)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_valid_mode_and_refuses_junk() {
        let path = std::env::temp_dir().join("qsnative-power-mode-test");
        write_at(&path, "performance").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "performance");
        assert!(write_at(&path, "turbo").is_err());
        assert_eq!(fs::read_to_string(&path).unwrap(), "performance");
        let _ = fs::remove_file(&path);
    }
}
