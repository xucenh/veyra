use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::thread;
use std::time::{Duration, SystemTime};

mod nightlight;

const DEFAULT_REL: &str = ".config/quickshell/matugen.colors";
const WALLPAPER_REL: &str = ".config/quickshell/wallpaper.state";
const POLL: Duration = Duration::from_millis(1000);
const TARGET: &str = "colors";
const FUNC: &str = "update";

fn home() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/root".into()))
}

fn colors_path() -> PathBuf {
    if let Ok(p) = env::var("QSNATIVE_COLORS") {
        return PathBuf::from(p);
    }
    home().join(DEFAULT_REL)
}

fn wallpaper_path() -> PathBuf {
    if let Ok(p) = env::var("QSNATIVE_WALLPAPER") {
        return PathBuf::from(p);
    }
    home().join(WALLPAPER_REL)
}

fn parse(text: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let Some((name, value)) = line.split_once(':') {
            let name = name.trim();
            let value = value.trim();
            if !name.is_empty() && !value.is_empty() {
                out.push((name.to_string(), value.to_string()));
            }
        }
    }
    out
}

fn to_json(pairs: &[(String, String)]) -> String {
    let mut s = String::from("{");
    for (i, (k, v)) in pairs.iter().enumerate() {
        if i > 0 {
            s.push(',');
        }
        s.push('"');
        s.push_str(k);
        s.push_str("\":\"");
        s.push_str(v);
        s.push('"');
    }
    s.push('}');
    s
}

fn read_json() -> Result<String, String> {
    let path = colors_path();
    let text = fs::read_to_string(&path)
        .map_err(|e| format!("read {}: {e}", path.display()))?;
    let pairs = parse(&text);
    if pairs.is_empty() {
        return Err(format!("no colors parsed from {}", path.display()));
    }
    Ok(to_json(&pairs))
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

fn cmd_read() -> Result<(), String> {
    println!("{}", read_json()?);
    Ok(())
}

fn cmd_send() -> Result<(), String> {
    push(&read_json()?)
}

fn mtime(path: &PathBuf) -> Option<SystemTime> {
    fs::metadata(path).ok().and_then(|m| m.modified().ok())
}

fn cmd_watch() -> Result<(), String> {
    let path = colors_path();
    let mut last = mtime(&path);
    if last.is_none() {
        eprintln!("qsnative watch: waiting for {}", path.display());
    }
    loop {
        thread::sleep(POLL);
        let now = mtime(&path);
        if now != last {
            last = now;
            if now.is_none() {
                continue;
            }
            match read_json().and_then(|j| push(&j)) {
                Ok(()) => eprintln!("qsnative watch: pushed colors"),
                Err(e) => eprintln!("qsnative watch: {e}"),
            }
        }
    }
}

fn wallpaper_get() -> Result<(), String> {
    let path = wallpaper_path();
    match fs::read_to_string(&path) {
        Ok(s) => {
            println!("{}", s.trim());
            Ok(())
        }
        Err(_) => Ok(()),
    }
}

fn wallpaper_set(value: &str) -> Result<(), String> {
    let path = wallpaper_path();
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("mkdir {}: {e}", dir.display()))?;
    }
    fs::write(&path, value).map_err(|e| format!("write {}: {e}", path.display()))
}

fn main() {
    let mode = env::args().nth(1).unwrap_or_else(|| "read".into());
    let result = match mode.as_str() {
        "read" => cmd_read(),
        "send" => cmd_send(),
        "watch" => cmd_watch(),
        "wallpaper" => match env::args().nth(2).as_deref() {
            Some("get") => wallpaper_get(),
            Some("set") => match env::args().nth(3) {
                Some(v) => wallpaper_set(&v),
                None => Err("wallpaper set: missing path".into()),
            },
            other => Err(format!("unknown wallpaper mode {other:?} (get|set)")),
        },
        "nightlight" => match env::args().nth(2).as_deref() {
            Some("daemon") => nightlight::daemon(),
            Some("set") => {
                let args: Vec<String> = env::args().skip(3).collect();
                nightlight::set(&args)
            }
            other => Err(format!(
                "unknown nightlight mode {other:?} (daemon|set <kelvin> [gamma])"
            )),
        },
        other => Err(format!(
            "unknown mode '{other}' (read|send|watch|wallpaper|nightlight)"
        )),
    };
    if let Err(e) = result {
        eprintln!("qsnative: {e}");
        std::process::exit(1);
    }
}
