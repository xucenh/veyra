//! XDG discovery and the index the daemon serves.

use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

use super::parse::{self, Entry};

/// The whole application set, in deterministic order (lowercase name, then id).
pub struct Index {
    pub entries: Vec<Entry>,
}

/// Application directories in precedence order: `$XDG_DATA_HOME` first (the
/// user overrides the system), then each `$XDG_DATA_DIRS` entry, then the two
/// flatpak export dirs. First directory wins for a duplicate id.
///
/// The flatpak dirs are appended EXPLICITLY, not read from the environment: a
/// session started without flatpak's profile script (greetd, a bare compositor
/// exec) does not have them in `XDG_DATA_DIRS`, and that is exactly the case
/// where every flatpak app used to vanish. A session that DOES export them
/// lists each dir twice, so duplicates are dropped here instead of scanning and
/// watching the same directory twice.
///
/// Deliberately NOT `mime::app_dirs()`: that list is hardcoded, puts
/// `/usr/share` before the user's dir, and ignores `XDG_DATA_DIRS`.
pub fn dirs(data_home: &Path, data_dirs: &[PathBuf], home: &Path) -> Vec<PathBuf> {
    let mut out: Vec<PathBuf> = Vec::new();
    let mut add = |p: PathBuf| {
        if !out.contains(&p) {
            out.push(p);
        }
    };
    add(data_home.join("applications"));
    for d in data_dirs {
        add(d.join("applications"));
    }
    add(PathBuf::from("/var/lib/flatpak/exports/share/applications"));
    add(home.join(".local/share/flatpak/exports/share/applications"));
    out
}

/// Reads every `.desktop` file in `dirs` (no recursion: the XDG app dirs are
/// flat in practice) and returns the visible applications.
pub fn scan(dirs: &[PathBuf], locale: &str) -> Index {
    let mut seen: HashSet<String> = HashSet::new();
    let mut entries: Vec<Entry> = Vec::new();
    for dir in dirs {
        let Ok(rd) = fs::read_dir(dir) else {
            continue;
        };
        for file in rd.flatten() {
            let path = file.path();
            if path.extension().and_then(|e| e.to_str()) != Some("desktop") {
                continue;
            }
            let Some(id) = path.file_name().and_then(|n| n.to_str()).map(str::to_string) else {
                continue;
            };
            // Shadowing is by presence, not by validity: an id in an earlier
            // directory owns it even if that file is not an application.
            if !seen.insert(id.clone()) {
                continue;
            }
            let Ok(bytes) = fs::read(&path) else {
                continue;
            };
            let text = String::from_utf8_lossy(&bytes);
            if let Some(entry) = parse::parse(&id, &text, locale, &path) {
                entries.push(entry);
            }
        }
    }
    entries.sort_by(|a, b| {
        a.name
            .to_lowercase()
            .cmp(&b.name.to_lowercase())
            .then_with(|| a.id.cmp(&b.id))
    });
    Index { entries }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::sync::atomic::{AtomicU32, Ordering};

    static N: AtomicU32 = AtomicU32::new(0);

    fn tempdir() -> PathBuf {
        let d = std::env::temp_dir().join(format!(
            "veyra-desktop-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    fn write(dir: &Path, name: &str, body: &str) {
        fs::create_dir_all(dir).unwrap();
        fs::write(dir.join(name), body).unwrap();
    }

    #[test]
    fn precedence_and_filters() {
        let root = tempdir();
        let user = root.join("user");
        let system = root.join("system");
        write(&user, "dup.desktop", "[Desktop Entry]\nType=Application\nName=User Dup\nExec=u\n");
        write(&system, "dup.desktop", "[Desktop Entry]\nType=Application\nName=System Dup\nExec=s\n");
        write(&system, "only.desktop", "[Desktop Entry]\nType=Application\nName=System Only\nExec=s\n");
        write(&system, "hidden.desktop", "[Desktop Entry]\nType=Application\nName=Hidden\nHidden=true\n");
        write(&system, "nodisplay.desktop", "[Desktop Entry]\nType=Application\nName=NoDisplay\nNoDisplay=true\nExec=n\n");
        write(&system, "bad-exec.desktop", "[Desktop Entry]\nType=Application\nName=Bad Exec\nExec=x %d\n");

        let idx = scan(&[user, system], "en_US.UTF-8");
        let names: Vec<&str> = idx.entries.iter().map(|e| e.name.as_str()).collect();
        // NoDisplay stays in the index (one scan serves the MIME page too);
        // the query drops it from launcher rows.
        assert_eq!(names, vec!["Bad Exec", "NoDisplay", "System Only", "User Dup"]);
        assert!(idx.entries.iter().find(|e| e.name == "NoDisplay").unwrap().no_display);
        assert!(!idx.entries.iter().find(|e| e.name == "System Only").unwrap().no_display);

        // An unexpandable Exec stays indexed: QML's execute() fallback handles it.
        let bad = idx.entries.iter().find(|e| e.name == "Bad Exec").unwrap();
        assert!(bad.command.is_empty());
        assert_eq!(idx.entries.iter().find(|e| e.name == "User Dup").unwrap().command, vec!["u"]);
    }

    #[test]
    fn deterministic_order_is_name_then_id() {
        let root = tempdir();
        let a = root.join("a");
        write(&a, "z.desktop", "[Desktop Entry]\nType=Application\nName=same\nExec=z\n");
        write(&a, "b.desktop", "[Desktop Entry]\nType=Application\nName=same\nExec=b\n");
        write(&a, "A.desktop", "[Desktop Entry]\nType=Application\nName=Alpha\nExec=a\n");
        let idx = scan(&[a], "");
        let ids: Vec<&str> = idx.entries.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(ids, vec!["A.desktop", "b.desktop", "z.desktop"]);
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn dirs_put_the_user_first_and_read_xdg_data_dirs() {
        // The flatpak exports are also in XDG_DATA_DIRS here, as flatpak's
        // profile script leaves them: each must appear once, first come.
        let out = dirs(
            Path::new("/home/u/.local/share"),
            &[
                PathBuf::from("/home/u/.local/share/flatpak/exports/share"),
                PathBuf::from("/usr/local/share"),
                PathBuf::from("/usr/share"),
            ],
            Path::new("/home/u"),
        );
        assert_eq!(
            out,
            vec![
                PathBuf::from("/home/u/.local/share/applications"),
                PathBuf::from("/home/u/.local/share/flatpak/exports/share/applications"),
                PathBuf::from("/usr/local/share/applications"),
                PathBuf::from("/usr/share/applications"),
                PathBuf::from("/var/lib/flatpak/exports/share/applications"),
            ]
        );
    }
}
