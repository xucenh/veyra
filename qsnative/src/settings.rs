use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::thread;
use std::time::{Duration, SystemTime};

const SETTINGS_REL: &str = ".config/quickshell/settings.json";
const POLL: Duration = Duration::from_millis(1000);
const TARGET: &str = "settings";
const FUNC: &str = "update";

fn home() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/root".into()))
}

pub fn settings_path() -> PathBuf {
    if let Ok(p) = env::var("QSNATIVE_SETTINGS") {
        return PathBuf::from(p);
    }
    home().join(SETTINGS_REL)
}

fn mtime(path: &PathBuf) -> Option<SystemTime> {
    fs::metadata(path).ok().and_then(|m| m.modified().ok())
}

fn push(json: &str) -> Result<(), String> {
    let status = Command::new("qs")
        .args(["ipc", "call", TARGET, FUNC, json])
        .status()
        .map_err(|e| format!("spawn qs: {e}"))?;
    if status.success() {
        Ok(())
    } else {
        Err(format!("qs ipc call failed: {status}"))
    }
}

pub fn get() -> Result<(), String> {
    let path = settings_path();
    match fs::read_to_string(&path) {
        Ok(s) => {
            let t = s.trim();
            if t.is_empty() {
                println!("{{}}");
            } else {
                println!("{t}");
            }
            Ok(())
        }
        Err(_) => {
            // Missing file = defaults; QML keeps built-ins.
            println!("{{}}");
            Ok(())
        }
    }
}

pub fn set(json: &str) -> Result<(), String> {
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
    fs::write(&path, t).map_err(|e| format!("write {}: {e}", path.display()))
}

pub fn watch() -> Result<(), String> {
    let path = settings_path();
    let mut last = mtime(&path);
    if last.is_none() {
        eprintln!("qsnative settings-watch: waiting for {}", path.display());
    }
    loop {
        thread::sleep(POLL);
        let now = mtime(&path);
        if now != last {
            last = now;
            if now.is_none() {
                continue;
            }
            match fs::read_to_string(&path) {
                Ok(text) => {
                    let t = text.trim().to_string();
                    if t.is_empty() {
                        continue;
                    }
                    match push(&t) {
                        Ok(()) => eprintln!("qsnative settings-watch: pushed settings"),
                        Err(e) => eprintln!("qsnative settings-watch: {e}"),
                    }
                }
                Err(e) => eprintln!("qsnative settings-watch: {e}"),
            }
        }
    }
}
