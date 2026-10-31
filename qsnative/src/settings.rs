use std::env;
use std::fs;
use std::path::PathBuf;

const SETTINGS_REL: &str = ".config/quickshell/settings.json";

fn home() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/root".into()))
}

pub fn settings_path() -> PathBuf {
    if let Ok(p) = env::var("QSNATIVE_SETTINGS") {
        return PathBuf::from(p);
    }
    home().join(SETTINGS_REL)
}

/// Current settings text, trimmed. Missing/empty file = `{}` (the defaults
/// live in QML, so an absent file is not an error).
pub fn read() -> Result<String, String> {
    match fs::read_to_string(settings_path()) {
        Ok(s) => {
            let t = s.trim();
            Ok(if t.is_empty() { "{}".into() } else { t.to_string() })
        }
        Err(_) => Ok("{}".into()),
    }
}

pub fn get() -> Result<(), String> {
    println!("{}", read()?);
    Ok(())
}

/// Validate + replace settings.json atomically. Temp file + rename means the
/// shell's FileView never reads a half-written document, and the previous good
/// file survives a crash mid-write.
pub fn write(json: &str) -> Result<(), String> {
    let path = settings_path();
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("mkdir {}: {e}", dir.display()))?;
    }
    // Minimal validation: must look like a JSON object; otherwise refuse so a
    // truncated write can never brick the next startup.
    let t = json.trim();
    if !(t.starts_with('{') && t.ends_with('}')) {
        return Err("settings set: expected a JSON object".into());
    }
    let tmp = path.with_extension("json.tmp");
    fs::write(&tmp, t).map_err(|e| format!("write {}: {e}", tmp.display()))?;
    fs::rename(&tmp, &path).map_err(|e| format!("rename {}: {e}", path.display()))
}

pub fn set(json: &str) -> Result<(), String> {
    write(json)
}

/// Block for the lifetime of the process, calling `on_text` with the settings
/// text whenever the file changes on disk (a hand edit, or a one-shot
/// `qsnative settings set`). The inotify watch lives in `watch::file_changed`,
/// so the shell and the daemon are not two observers of one file.
pub fn watch(on_text: impl FnMut(&str)) {
    crate::watch::file_changed(settings_path(), on_text);
}
