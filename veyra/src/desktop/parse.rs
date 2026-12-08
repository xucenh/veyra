//! Desktop-entry parsing: keys, localized names, and the strict `Exec`
//! tokenizer (Desktop Entry Spec, "The Exec key").
//!
//! Strict on purpose. An entry whose `Exec` cannot be expanded comes back with
//! `command: []`, and the shell falls back to Quickshell's
//! `DesktopEntry.execute()`. Guessing at a malformed Exec would launch
//! something the file never asked for.

use std::path::Path;

/// One application, as the shell needs it.
#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub id: String,
    pub name: String,
    pub icon: String,
    pub startup_class: String,
    /// Empty when the `Exec` key could not be expanded strictly.
    pub command: Vec<String>,
    pub working_directory: String,
    pub run_in_terminal: bool,
    /// `NoDisplay=true`: not a launcher row (URL handlers, tweak tools). Kept
    /// in the index because MIME handler names/icons come from these files.
    pub no_display: bool,
    /// Lowercase haystacks beyond the name: exec basenames + the id tail.
    pub tokens: Vec<String>,
}

/// Parses one `.desktop` file. `None` when it is not a visible application
/// (`Type` != `Application`, or `Hidden=true`).
///
/// `NoDisplay=true` entries are KEPT in the index (MIME handler names and
/// icons come from those same files) and flagged, so the launcher query can
/// leave them out. The desktop-entry spec's rule — not shown in menus — is a
/// launcher rule, not an index rule.
pub fn parse(id: &str, text: &str, locale: &str, path: &Path) -> Option<Entry> {
    let mut kv: Vec<(&str, &str)> = Vec::new();
    let mut in_main = false;
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') {
            // `[Desktop Action …]` groups are not part of the entry.
            in_main = line == "[Desktop Entry]";
            continue;
        }
        if !in_main {
            continue;
        }
        if let Some((k, v)) = line.split_once('=') {
            kv.push((k.trim(), v.trim()));
        }
    }
    let get = |key: &str| kv.iter().find(|(k, _)| *k == key).map(|(_, v)| *v);

    if get("Type") != Some("Application") || get("Hidden") == Some("true") {
        return None;
    }

    let name = localized(&kv, "Name", locale)
        .map(str::to_string)
        .unwrap_or_else(|| id.to_string());
    let icon = get("Icon").unwrap_or("").to_string();
    let startup_class = get("StartupWMClass").unwrap_or("").to_string();
    let working_directory = get("Path").unwrap_or("").to_string();
    let run_in_terminal = get("Terminal") == Some("true");
    let no_display = get("NoDisplay") == Some("true");
    let file = path.to_string_lossy();
    let command = get("Exec")
        .and_then(|exec| expand_exec(exec, &name, &icon, &file))
        .unwrap_or_default();
    let tokens = search_tokens(&command, id);

    Some(Entry {
        id: id.to_string(),
        name,
        icon,
        startup_class,
        command,
        working_directory,
        run_in_terminal,
        no_display,
        tokens,
    })
}

/// `Name[xx_YY]` → `Name[xx]` → `Name`, from an `LC_ALL`/`LC_MESSAGES`/`LANG`
/// style locale (`en_US.UTF-8`). Resolved once per scan, never per query.
fn localized<'a>(kv: &[(&'a str, &'a str)], key: &str, locale: &str) -> Option<&'a str> {
    let base = locale.split('.').next().unwrap_or(locale);
    let base = base.split('@').next().unwrap_or(base);
    let lang = base.split('_').next().unwrap_or(base);
    let mut cands: Vec<String> = Vec::new();
    if !base.is_empty() {
        cands.push(format!("{key}[{base}]"));
    }
    if !lang.is_empty() && lang != base {
        cands.push(format!("{key}[{lang}]"));
    }
    cands.push(key.to_string());
    for cand in cands {
        if let Some((_, v)) = kv.iter().find(|(k, _)| *k == cand) {
            if !v.is_empty() {
                return Some(v);
            }
        }
    }
    None
}

/// Extra search haystacks, in the same order the QML launcher used: the first
/// two non-option argv tokens that are not shell wrappers, then the id tail
/// (flatpak-style commands). `genericName`/`keywords` are deliberately NOT
/// used: long free text made fuzzy matches scatter onto unrelated apps.
fn search_tokens(command: &[String], id: &str) -> Vec<String> {
    const WRAPPERS: [&str; 8] = ["sh", "bash", "dash", "env", "flatpak", "snap", "nohup", "run"];
    let mut out: Vec<String> = Vec::new();
    for tok in command {
        if tok.starts_with('-') || tok.starts_with('%') {
            continue;
        }
        let base = tok.rsplit('/').next().unwrap_or("");
        if base.is_empty() || WRAPPERS.contains(&base) {
            continue;
        }
        let base = base.to_lowercase();
        if !out.contains(&base) {
            out.push(base);
        }
        if out.len() >= 2 {
            break;
        }
    }
    let tail = id.rsplit(['.', '/']).next().unwrap_or("");
    if !tail.is_empty() && tail != id && !out.iter().any(|t| t == tail) {
        out.push(tail.to_lowercase());
    }
    out
}

/// Expands the `Exec` value into an argv, or `None` when it is not strictly
/// valid. `%f %u %F %U` are dropped (the launcher passes no file/URL),
/// `%i` becomes `--icon <icon>` only when an icon exists, `%c`/`%k` expand,
/// `%%` is a literal percent, and any other `%X` rejects the whole entry.
fn expand_exec(exec: &str, name: &str, icon: &str, file: &str) -> Option<Vec<String>> {
    let args = tokenize(exec)?;
    let mut out: Vec<String> = Vec::new();
    for arg in args {
        if arg == "%i" {
            if !icon.is_empty() {
                out.push("--icon".to_string());
                out.push(icon.to_string());
            }
            continue;
        }
        let mut tok = String::new();
        let mut it = arg.chars();
        while let Some(c) = it.next() {
            if c != '%' {
                tok.push(c);
                continue;
            }
            match it.next() {
                Some('f' | 'u' | 'F' | 'U') => {}
                Some('c') => tok.push_str(name),
                Some('k') => tok.push_str(file),
                Some('%') => tok.push('%'),
                _ => return None,
            }
        }
        if !tok.is_empty() {
            out.push(tok);
        }
    }
    if out.is_empty() {
        None
    } else {
        Some(out)
    }
}

/// Splits on unquoted whitespace. Only double quotes group, and only
/// `\" \` \$ \\` are escapes — everything else is reserved by the spec, so an
/// unknown escape or an unterminated quote rejects the entry.
fn tokenize(exec: &str) -> Option<Vec<String>> {
    let mut out: Vec<String> = Vec::new();
    let mut cur = String::new();
    let mut quoted = false;
    let mut has = false; // a quoted empty string is still an argument
    let mut chars = exec.chars();
    while let Some(c) = chars.next() {
        match c {
            c if c.is_whitespace() && !quoted => {
                if has {
                    out.push(std::mem::take(&mut cur));
                    has = false;
                }
            }
            '"' => {
                quoted = !quoted;
                has = true;
            }
            '\\' if quoted => match chars.next() {
                Some(e @ ('"' | '`' | '$' | '\\')) => cur.push(e),
                _ => return None,
            },
            c => {
                cur.push(c);
                has = true;
            }
        }
    }
    if quoted {
        return None;
    }
    if has {
        out.push(cur);
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn parse_text(id: &str, text: &str) -> Option<Entry> {
        parse(id, text, "en_US.UTF-8", &PathBuf::from("/tmp/applications/x.desktop"))
    }

    const BASE: &str = "[Desktop Entry]\nType=Application\nName=Firefox\nExec=firefox %u\n";

    #[test]
    fn basic_entry_and_field_codes() {
        let e = parse_text("firefox.desktop", BASE).unwrap();
        assert_eq!(e.name, "Firefox");
        assert_eq!(e.command, vec!["firefox"]);

        let e = parse_text(
            "x.desktop",
            "[Desktop Entry]\nType=Application\nName=Thing\nIcon=thing\nExec=app --file=%f --icon %i %c %k %%\n",
        )
        .unwrap();
        assert_eq!(
            e.command,
            vec![
                "app",
                "--file=",
                "--icon",
                "--icon",
                "thing",
                "Thing",
                "/tmp/applications/x.desktop",
                "%"
            ]
        );
        // Exec basenames first, then the id tail (same rule the old QML
        // `searchTokens` used), so a flatpak id still matches its app name.
        assert_eq!(e.tokens, vec!["app", "thing", "desktop"]);
    }

    #[test]
    fn quoting_and_escapes() {
        let e = parse_text(
            "q.desktop",
            "[Desktop Entry]\nType=Application\nName=Q\nExec=app \"two words\" \"esc\\\"aped\" plain\n",
        )
        .unwrap();
        assert_eq!(e.command, vec!["app", "two words", "esc\"aped", "plain"]);

        // Reserved/unknown escape and an unterminated quote are not guessed at.
        assert_eq!(
            parse_text("bad.desktop", "[Desktop Entry]\nType=Application\nName=B\nExec=a \"x\\ny\"\n")
                .unwrap()
                .command,
            Vec::<String>::new()
        );
        assert_eq!(
            parse_text("bad2.desktop", "[Desktop Entry]\nType=Application\nName=B\nExec=a \"unterminated\n")
                .unwrap()
                .command,
            Vec::<String>::new()
        );
    }

    #[test]
    fn unsupported_field_code_makes_the_entry_unexpandable() {
        for exec in ["app %d", "app %v", "app %n", "app %", "app --x=%i"] {
            let text = format!("[Desktop Entry]\nType=Application\nName=U\nExec={exec}\n");
            let e = parse_text("u.desktop", &text).unwrap();
            assert!(e.command.is_empty(), "{exec} should be unexpandable");
        }
    }

    #[test]
    fn localized_name_precedence() {
        let text = "[Desktop Entry]\nType=Application\nName=English\nName[en]=English lang\nName[en_US]=US\nExec=x\n";
        assert_eq!(parse("a.desktop", text, "en_US.UTF-8", &PathBuf::from("/x")).unwrap().name, "US");
        assert_eq!(parse("a.desktop", text, "en_GB.UTF-8", &PathBuf::from("/x")).unwrap().name, "English lang");
        assert_eq!(parse("a.desktop", text, "de_DE.UTF-8", &PathBuf::from("/x")).unwrap().name, "English");
    }

    #[test]
    fn hidden_and_non_application_are_skipped_no_display_is_flagged() {
        assert!(parse_text("h.desktop", "[Desktop Entry]\nType=Application\nHidden=true\nName=H\n").is_none());
        assert!(parse_text("l.desktop", "[Desktop Entry]\nType=Link\nName=L\n").is_none());
        let text = "[Desktop Entry]\nType=Application\nName=N\nExec=n\n";
        let e = parse_text("n.desktop", &format!("{text}NoDisplay=true\n")).unwrap();
        assert_eq!(e.name, "N");
        assert!(e.no_display);
        assert!(!parse_text("v.desktop", &format!("{text}NoDisplay=false\n")).unwrap().no_display);
        assert!(!parse_text("a.desktop", text).unwrap().no_display);
    }
}
