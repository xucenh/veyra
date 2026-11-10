//! niri's look files + the shell's one-shot state files.
//!
//! Both used to be `sh -c "printf … > file"` forks from QML: `NiriLook.qml`
//! batched seven file redirects into one `sh`, `NightLight.qml` forked a `sh`
//! per debounced slider release, and `Profiles.qml` forked `rm -f` for a legacy
//! cache file. File writes are the daemon's job — and they are the one place
//! where a bad value can silently disable a whole composer config.
//!
//! Wire (through `Store.rpc`, the shell's one client):
//!   look.push {toggles:{gaps,shadow,blur,animations},cornerRadius,borderWidth,
//!              opacity,blur:{passes,offset,noise,saturation},
//!              shadow:{softness,spread,offsetX,offsetY,behindWindow},
//!              palette:{primary,secondary,outline,error,shadow,
//!              tertiary,primaryContainer,errorContainer}}
//!       -> {"files":11,"dir":"…"}
//!   state.put  {name,text} -> {"path":"…"}      (name whitelisted)
//!   state.drop {name}      -> {"removed":true}  (name whitelisted)
//!
//! `blur` is the shared tuning plus niri's own `offset` (services/NiriLook.qml);
//! it is written into `blur/on.kdl` next to the non-xray window rule. `shadow`
//! is the tuning shared with Hyprland/the shell, plus niri's `behindWindow`; it
//! is written into `shadow/on.kdl`. Each toggle still selects that file through
//! `<folder>/active.kdl`.
//!
//! Colours arrive as QML `color.toString()` (`#rrggbb`, or `#aarrggbb` when the
//! colour carries alpha). Every one is validated here and the alpha for each
//! role is applied here, so the `"undefined"` palette that once made niri reject
//! its whole config cannot be produced: a bad colour is a refused write and the
//! previous file survives.
//!
//! Env overrides (tests only): `QSNATIVE_NIRI_DIR`, `QSNATIVE_STATE_DIR`,
//! `QSNATIVE_CACHE_DIR`.
//!
//! `quickshell-colors.kdl` (included by the user's shared.kdl) also carries the
//! shell layer-rule that makes client-requested blur on `quickshell-bar` /
//! `quickshell-popups` (toasts share that namespace) non-xray; it is emitted
//! only while `toggles.blur` is on.

use std::fs;
use std::path::{Path, PathBuf};

use serde_json::{json, Value};

/// The four variant folders this module owns (folder, on variant, off variant).
/// `focus-ring` and `tab-indicator` are deliberately NOT managed: no UI option.
const TOGGLES: [(&str, &str, &str); 4] = [
    ("gaps", "on", "off"),
    ("shadow", "on", "off"),
    ("blur", "on", "off"),
    ("animations", "on", "off"),
];

/// Files under `~/.config/quickshell/` a caller may write.
const STATE_NAMES: [&str; 1] = ["nightlight"];
/// One-shot legacy files under `~/.cache/` a caller may delete.
const CACHE_NAMES: [&str; 1] = ["power-decor"];

fn env(var: &str) -> Option<String> {
    std::env::var(var).ok().filter(|v| !v.is_empty())
}

fn home() -> PathBuf {
    env("HOME").map(PathBuf::from).unwrap_or_default()
}

fn config_home() -> PathBuf {
    env("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".config"))
}

fn niri_dir() -> PathBuf {
    env("QSNATIVE_NIRI_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| config_home().join("niri"))
}

fn state_dir() -> PathBuf {
    env("QSNATIVE_STATE_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| config_home().join("quickshell"))
}

fn cache_dir() -> PathBuf {
    env("QSNATIVE_CACHE_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            env("XDG_CACHE_HOME")
                .map(PathBuf::from)
                .unwrap_or_else(|| home().join(".cache"))
        })
}

/// `#rrggbb` (or `#aarrggbb`, whose alpha is dropped: every role here sets its
/// own) → lowercase `rrggbb`. `None` for anything else, which is what makes a
/// malformed palette a refused write instead of a broken config.
fn rgb(value: &str) -> Option<String> {
    let hex = value.strip_prefix('#')?;
    let hex = match hex.len() {
        6 => hex,
        8 => &hex[2..],
        _ => return None,
    };
    if hex.chars().all(|c| c.is_ascii_hexdigit()) {
        Some(hex.to_ascii_lowercase())
    } else {
        None
    }
}

fn arg_text(v: &Value, key: &str) -> String {
    v.get(key).and_then(Value::as_str).unwrap_or_default().to_string()
}

/// A finite float from `v[key]`, clamped to `[lo, hi]`; `default` for absent,
/// wrong-type or non-finite values (a bad slider value must never produce a
/// broken niri config).
fn arg_f64(v: &Value, key: &str, default: f64, lo: f64, hi: f64) -> f64 {
    v.get(key)
        .and_then(Value::as_f64)
        .filter(|x| x.is_finite())
        .unwrap_or(default)
        .clamp(lo, hi)
}

/// An integer from `v[key]`, clamped to `[lo, hi]`; `default` for absent or
/// wrong-type values.
fn arg_i64(v: &Value, key: &str, default: i64, lo: i64, hi: i64) -> i64 {
    v.get(key)
        .and_then(Value::as_i64)
        .unwrap_or(default)
        .clamp(lo, hi)
}

/// KDL-friendly decimal: 4 fractional digits max, no trailing zeros.
fn decimal(v: f64) -> String {
    let s = format!("{v:.4}");
    let s = s.trim_end_matches('0').trim_end_matches('.');
    if s.is_empty() { "0".to_string() } else { s.to_string() }
}

fn write(path: &Path, text: &str) -> Result<(), String> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("mkdir {}: {e}", dir.display()))?;
    }
    crate::atomic_write(path, text)
}

/// The whole palette file, from already-validated `rrggbb` hex parts.
struct Palette {
    primary: String,
    secondary: String,
    outline: String,
    error: String,
    shadow: String,
    tertiary: String,
    primary_container: String,
    error_container: String,
    /// `Settings.borderOpacity`: translucent (designed alpha) vs solid.
    translucent: bool,
}

impl Palette {
    fn parse(v: &Value, translucent: bool) -> Result<Self, String> {
        let get = |key: &str| -> Result<String, String> {
            let raw = arg_text(v, key);
            rgb(&raw).ok_or_else(|| format!("look.push: bad colour {key}={raw:?}"))
        };
        Ok(Self {
            primary: get("primary")?,
            secondary: get("secondary")?,
            outline: get("outline")?,
            error: get("error")?,
            shadow: get("shadow")?,
            tertiary: get("tertiary")?,
            primary_container: get("primaryContainer")?,
            error_container: get("errorContainer")?,
            translucent,
        })
    }

    /// Designed alpha when translucency is on, solid otherwise. Applies to every
    /// translucent niri role, not just the borders.
    fn a<'a>(&self, base: &'a str) -> &'a str {
        if self.translucent {
            base
        } else {
            "ff"
        }
    }

    fn kdl(&self, blur_layers: bool) -> String {
        let c = |hex: &str, alpha: &str| format!("#{hex}{alpha}");
        let solid = |hex: &str| format!("#{hex}");
        // Client-requested blur (bar + every panel) defaults to xray, which
        // blurs the WALLPAPER rather than the window underneath. Regular blur
        // costs more but is what "blur the background" means over a window.
        // Gated by the toggle: a layer rule alone also switches the effect on.
        let layer_rule = if blur_layers {
            concat!(
                "\n",
                "// Shell layer surfaces: non-xray blur behind the bar, panels and notifications.\n",
                "layer-rule {\n",
                "    match namespace=\"^quickshell-(bar|popups)$\"\n",
                "\n",
                "    background-effect {\n",
                "        xray false\n",
                "    }\n",
                "}\n",
            )
        } else {
            ""
        };
        format!(
            "// generated by quickshell (qsnative/src/look.rs) from matugen.colors.
// Do not edit: rewritten on every colour/toggle change and at startup.

// Keyboard-focused window carries the accent; layout.border.active-color
// below covers the active window of the OTHER outputs.
window-rule {{
    match is-focused=true
    border {{
        active-color \"{focused}\"
    }}
}}

layout {{
    border {{
        active-color   \"{active}\"
        inactive-color \"{inactive}\"
        urgent-color   \"{urgent}\"
    }}

    shadow {{
        color \"{shadow}\"
        inactive-color \"{shadow}\"
    }}

    // niri has no shadow for tabs, so the elevation is faked with a
    // light -> dark bevel per tab, darkest end toward the window.
    tab-indicator {{
        active-gradient   from=\"{primary}\" to=\"{tertiary}\" angle=90
        inactive-gradient from=\"{container}\" to=\"{container}\" angle=10
        urgent-gradient   from=\"{error}\" to=\"{error_container}\" angle=90
    }}

    insert-hint {{
        color \"{hint}\"
    }}
}}

overview {{
    backdrop-color \"{container}\"
}}

recent-windows {{
    highlight {{
        active-color \"{primary}\"
        urgent-color \"{error}\"
    }}
}}
{layer_rule}",
            focused = c(&self.primary, self.a("66")),
            active = c(&self.secondary, self.a("66")),
            inactive = c(&self.outline, self.a("66")),
            urgent = c(&self.error, self.a("66")),
            shadow = c(&self.shadow, self.a("a0")),
            hint = c(&self.primary, self.a("80")),
            primary = solid(&self.primary),
            tertiary = solid(&self.tertiary),
            container = solid(&self.primary_container),
            error = solid(&self.error),
            error_container = solid(&self.error_container),
            layer_rule = layer_rule,
        )
    }
}

/// Writes every niri look file. The palette is validated BEFORE the first
/// write, so a bad colour leaves the previous config exactly as it was.
///
/// A session that is not niri is a silent no-op, exactly like the QML early
/// return it replaces: the shell instantiates this service on every compositor,
/// and a config for a compositor that is not running is nobody's to rewrite.
fn push(args: &Value) -> Result<String, String> {
    if env("NIRI_SOCKET").is_none() {
        return Ok(json!({ "files": 0, "skipped": "not a niri session" }).to_string());
    }
    let palette = Palette::parse(
        args.get("palette").unwrap_or(&Value::Null),
        args.get("opacity").and_then(Value::as_bool).unwrap_or(true),
    )?;
    let dir = niri_dir();
    let mut files = 0usize;

    let toggles = args.get("toggles").unwrap_or(&Value::Null);
    for (folder, on, off) in TOGGLES {
        let enabled = toggles.get(folder).and_then(Value::as_bool).unwrap_or(false);
        let body = format!("include \"{}.kdl\"\n", if enabled { on } else { off });
        write(&dir.join(folder).join("active.kdl"), &body)?;
        files += 1;
    }

    // Blur tuning, shared with Hyprland where the option names overlap. niri
    // keeps its own multiplier (`offset`); the extra `window-rule` is the same
    // one blur/on.kdl always carried and is inert while the toggle is off.
    let blur = args.get("blur").unwrap_or(&Value::Null);
    let passes = blur
        .get("passes")
        .and_then(Value::as_i64)
        .unwrap_or(5)
        .clamp(1, 10);
    let offset = arg_f64(blur, "offset", 0.0, 0.0, 10.0);
    let noise = arg_f64(blur, "noise", 0.0, 0.0, 1.0);
    let saturation = arg_f64(blur, "saturation", 1.0, 0.0, 2.0);
    write(
        &dir.join("blur").join("on.kdl"),
        &format!(
            "// generated by quickshell (qsnative/src/look.rs): blur tuning\n\
             blur {{\n    passes {passes}\n    offset {}\n    noise {}\n    saturation {}\n}}\n\
             \n\
             window-rule {{\n    background-effect {{\n        blur true\n        xray false\n    }}\n}}\n",
            decimal(offset),
            decimal(noise),
            decimal(saturation),
        ),
    )?;
    files += 1;

    // Shadow tuning, shared with Hyprland/the shell where the option exists
    // (softness, offset) and niri's own spread/behind-window. The `on` here is
    // what shadow/active.kdl selects; the colour itself stays in
    // quickshell-colors.kdl.
    let shadow = args.get("shadow").unwrap_or(&Value::Null);
    let softness = arg_i64(shadow, "softness", 14, 0, 24);
    let spread = arg_i64(shadow, "spread", 2, 0, 8);
    let offset_x = arg_i64(shadow, "offsetX", 0, -8, 8);
    let offset_y = arg_i64(shadow, "offsetY", 0, -8, 8);
    let behind_window = shadow
        .get("behindWindow")
        .and_then(Value::as_bool)
        .unwrap_or(true);
    write(
        &dir.join("shadow").join("on.kdl"),
        &format!(
            "// generated by quickshell (qsnative/src/look.rs): shadow tuning\n\
             layout {{\n    shadow {{\n        on\n        softness {softness}\n        spread {spread}\n        offset x={offset_x} y={offset_y}\n        draw-behind-window {behind_window}\n    }}\n}}\n"
        ),
    )?;
    files += 1;

    // Window corners: radius = effectiveRoundness * base, the same knob the
    // shell's Radii use (0 => square, exactly like corners/off.kdl).
    let radius = args.get("cornerRadius").and_then(Value::as_i64).unwrap_or(0);
    let corners = dir.join("corners");
    if radius > 0 {
        write(
            &corners.join("on.kdl"),
            &format!(
                "// generated by quickshell (qsnative/src/look.rs): window corner radius\n\
                 window-rule {{\n    geometry-corner-radius {radius}\n}}\n"
            ),
        )?;
        write(&corners.join("active.kdl"), "include \"on.kdl\"\n")?;
    } else {
        write(&corners.join("active.kdl"), "include \"off.kdl\"\n")?;
    }
    files += 2;

    // Window border: same width as the shell's hairline (0 => border off).
    let width = args.get("borderWidth").and_then(Value::as_i64).unwrap_or(0);
    let border = dir.join("border");
    if width > 0 {
        write(
            &border.join("on.kdl"),
            &format!(
                "// generated by quickshell (qsnative/src/look.rs): window border width\n\
                 layout {{\n    border {{\n        on\n        width {width}\n    }}\n}}\n"
            ),
        )?;
        write(&border.join("active.kdl"), "include \"on.kdl\"\n")?;
    } else {
        write(&border.join("active.kdl"), "include \"off.kdl\"\n")?;
    }
    files += 2;

    // The whole palette, in the one file shared.kdl includes (optional=true).
    // The shell-blur layer rule rides here too: it must match the runtime
    // blur toggle, and this file is the generated config shared.kdl includes.
    write(
        &dir.join("quickshell-colors.kdl"),
        &palette.kdl(
            toggles.get("blur").and_then(Value::as_bool).unwrap_or(false),
        ),
    )?;
    files += 1;

    Ok(json!({ "files": files, "dir": dir.display().to_string() }).to_string())
}

fn state_path(name: &str) -> Option<PathBuf> {
    STATE_NAMES
        .contains(&name)
        .then(|| state_dir().join(format!("{name}.state")))
}

fn cache_path(name: &str) -> Option<PathBuf> {
    CACHE_NAMES.contains(&name).then(|| cache_dir().join(name))
}

fn put_state(args: &Value) -> Result<String, String> {
    let name = arg_text(args, "name");
    let Some(path) = state_path(&name) else {
        return Err(format!("state.put: unknown name {name:?}"));
    };
    // One value per file, newline-terminated: the shell reads it with FileView
    // and splits on whitespace.
    let text = format!("{}\n", arg_text(args, "text").trim());
    write(&path, &text)?;
    Ok(json!({ "path": path.display().to_string() }).to_string())
}

fn drop_state(args: &Value) -> Result<String, String> {
    let name = arg_text(args, "name");
    let Some(path) = cache_path(&name) else {
        return Err(format!("state.drop: unknown name {name:?}"));
    };
    // Absent is the normal case after the first run: not an error.
    if path.exists() {
        fs::remove_file(&path).map_err(|e| format!("remove {}: {e}", path.display()))?;
    }
    Ok(json!({ "removed": true }).to_string())
}

/// One op per call, on the control connection's own thread (a push rewrites
/// seven small files; nothing here is on a keystroke path).
pub fn dispatch(op: &str, args: &str) -> Result<String, String> {
    let a: Value = if args.trim().is_empty() {
        json!({})
    } else {
        serde_json::from_str(args).map_err(|e| format!("bad args: {e}"))?
    };
    match op {
        "look.push" => push(&a),
        "state.put" => put_state(&a),
        "state.drop" => drop_state(&a),
        other => Err(format!("unknown look op {other}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> PathBuf {
        let dir = std::env::temp_dir().join(format!("qsnative-look-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("niri")).unwrap();
        fs::create_dir_all(dir.join("state")).unwrap();
        fs::create_dir_all(dir.join("cache")).unwrap();
        std::env::set_var("QSNATIVE_NIRI_DIR", dir.join("niri"));
        std::env::set_var("QSNATIVE_STATE_DIR", dir.join("state"));
        std::env::set_var("QSNATIVE_CACHE_DIR", dir.join("cache"));
        // `look.push` refuses outside a niri session; the fixture is one.
        std::env::set_var("NIRI_SOCKET", dir.join("niri.sock"));
        dir
    }

    const PALETTE: &str = r##""palette":{"primary":"#aabbcc","secondary":"#112233",
        "outline":"#445566","error":"#ff0000","shadow":"#000000",
        "tertiary":"#00ff00","primaryContainer":"#123456","errorContainer":"#654321"}"##;

    fn push_args(radius: i64, width: i64, opacity: bool) -> String {
        format!(
            r#"{{"toggles":{{"gaps":true,"shadow":false,"blur":true,"animations":false}},
               "blur":{{"passes":7,"offset":2.5,"noise":0.02,"saturation":1.5}},
               "shadow":{{"softness":18,"spread":4,"offsetX":3,"offsetY":-2,
                         "behindWindow":false}},
               "cornerRadius":{radius},"borderWidth":{width},"opacity":{opacity},{PALETTE}}}"#
        )
    }

    #[test]
    fn writes_every_file_and_refuses_bad_colours() {
        let _guard = crate::store::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = fixture();
        let niri = dir.join("niri");

        dispatch("look.push", &push_args(18, 3, true)).unwrap();
        assert_eq!(
            fs::read_to_string(niri.join("gaps/active.kdl")).unwrap(),
            "include \"on.kdl\"\n"
        );
        assert_eq!(
            fs::read_to_string(niri.join("shadow/active.kdl")).unwrap(),
            "include \"off.kdl\"\n"
        );
        assert!(fs::read_to_string(niri.join("corners/on.kdl"))
            .unwrap()
            .contains("geometry-corner-radius 18"));
        assert!(fs::read_to_string(niri.join("border/on.kdl"))
            .unwrap()
            .contains("width 3"));

        // Shadow tuning lands in shadow/on.kdl; the toggle still picks the
        // active file.
        let shadow = fs::read_to_string(niri.join("shadow/on.kdl")).unwrap();
        assert!(shadow.contains("softness 18"));
        assert!(shadow.contains("spread 4"));
        assert!(shadow.contains("offset x=3 y=-2"));
        assert!(shadow.contains("draw-behind-window false"));
        assert!(shadow.contains("on"));

        // Blur tuning lands in the generated on.kdl with its window rule.
        let blur = fs::read_to_string(niri.join("blur/on.kdl")).unwrap();
        assert!(blur.contains("passes 7"));
        assert!(blur.contains("offset 2.5"));
        assert!(blur.contains("noise 0.02"));
        assert!(blur.contains("saturation 1.5"));
        assert!(blur.contains("blur true"));
        assert!(blur.contains("xray false"));

        // Out-of-range tuning is clamped instead of producing a broken config.
        let clamped = push_args(18, 3, true).replace(
            r#""passes":7,"offset":2.5,"noise":0.02,"saturation":1.5"#,
            r#""passes":99,"offset":-4,"noise":9,"saturation":"bad""#,
        );
        dispatch("look.push", &clamped).unwrap();
        let blur = fs::read_to_string(niri.join("blur/on.kdl")).unwrap();
        assert!(blur.contains("passes 10"));
        assert!(blur.contains("offset 0"));
        assert!(blur.contains("noise 1"));
        assert!(blur.contains("saturation 1"));

        // Same for shadow tuning.
        let clamped_shadow = push_args(18, 3, true).replace(
            r#""softness":18,"spread":4,"offsetX":3,"offsetY":-2"#,
            r#""softness":99,"spread":-3,"offsetX":99,"offsetY":-99"#,
        );
        dispatch("look.push", &clamped_shadow).unwrap();
        let shadow = fs::read_to_string(niri.join("shadow/on.kdl")).unwrap();
        assert!(shadow.contains("softness 24"));
        assert!(shadow.contains("spread 0"));
        assert!(shadow.contains("offset x=8 y=-8"));

        // Translucent roles carry the designed alpha; gradients stay solid.
        let colours = fs::read_to_string(niri.join("quickshell-colors.kdl")).unwrap();
        assert!(colours.contains("active-color \"#aabbcc66\""));
        assert!(colours.contains("color \"#000000a0\""));
        assert!(colours.contains("active-gradient   from=\"#aabbcc\" to=\"#00ff00\" angle=90"));
        assert!(!colours.contains("undefined"));
        // Shell layer blur must not use niri's default xray mode.
        assert!(colours.contains("xray false"));
        assert!(colours.contains("^quickshell-(bar|popups)$"));

        // Blur off removes the layer rule entirely (a bare xray rule would
        // still switch the background effect on).
        let no_blur = push_args(18, 3, true).replace("\"blur\":true", "\"blur\":false");
        dispatch("look.push", &no_blur).unwrap();
        assert!(!fs::read_to_string(niri.join("quickshell-colors.kdl"))
            .unwrap()
            .contains("xray false"));

        // Opacity off = solid, everywhere.
        dispatch("look.push", &push_args(18, 0, false)).unwrap();
        let colours = fs::read_to_string(niri.join("quickshell-colors.kdl")).unwrap();
        assert!(colours.contains("active-color \"#aabbccff\""));
        assert!(colours.contains("color \"#000000ff\""));
        // Radius > 0 but width 0: corners still on, border off.
        assert_eq!(
            fs::read_to_string(niri.join("border/active.kdl")).unwrap(),
            "include \"off.kdl\"\n"
        );

        // Radius 0 switches corners off and leaves the previous on.kdl alone.
        dispatch("look.push", &push_args(0, 0, true)).unwrap();
        assert_eq!(
            fs::read_to_string(niri.join("corners/active.kdl")).unwrap(),
            "include \"off.kdl\"\n"
        );

        // A malformed palette refuses the whole push and keeps what is on disk.
        let before = fs::read_to_string(niri.join("quickshell-colors.kdl")).unwrap();
        let bad = push_args(0, 0, true).replace("#aabbcc", "undefined");
        assert!(dispatch("look.push", &bad).is_err());
        assert_eq!(
            fs::read_to_string(niri.join("quickshell-colors.kdl")).unwrap(),
            before
        );
        // 8-digit QML colours are accepted; the role alpha still wins.
        let with_alpha = push_args(18, 3, true).replace("#aabbcc", "#66aabbcc");
        dispatch("look.push", &with_alpha).unwrap();
        let colours = fs::read_to_string(niri.join("quickshell-colors.kdl")).unwrap();
        assert!(colours.contains("active-color \"#aabbcc66\""));
    }

    #[test]
    fn state_files_are_whitelisted_and_atomic() {
        let _guard = crate::store::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = fixture();

        dispatch("state.put", r#"{"name":"nightlight","text":"1 4000"}"#).unwrap();
        assert_eq!(
            fs::read_to_string(dir.join("state/nightlight.state")).unwrap(),
            "1 4000\n"
        );
        assert!(dispatch("state.put", r#"{"name":"../../etc/passwd","text":"x"}"#).is_err());

        fs::write(dir.join("cache/power-decor"), "x").unwrap();
        dispatch("state.drop", r#"{"name":"power-decor"}"#).unwrap();
        assert!(!dir.join("cache/power-decor").exists());
        // Running it again is fine: absent is the normal case.
        dispatch("state.drop", r#"{"name":"power-decor"}"#).unwrap();
        assert!(dispatch("state.drop", r#"{"name":"settings"}"#).is_err());
    }
}
