pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Hyprland twin of services/NiriLook.qml: the SAME Settings knobs that shape
// niri's config — gaps, blur, shadow (including the shared shadow tuning),
// animations, window corner radius, window border width, window palette — are
// applied to Hyprland from here, but NEVER by writing a file: ~/.config/hypr
// belongs to the user, so everything goes through ONE `hyprctl eval` of a
// single `hl.config({...})`.
//
// `hyprctl keyword` is NOT an option: since 0.55 Hyprland's config is Lua
// (hyprland.lua + hl.config) and keyword answers "keyword can't work with
// non-legacy parsers. Use eval.".
//
// Runtime values are persisted NOWHERE, so Hyprland forgets every one of them
// whenever it re-reads hyprland.lua — boot and `hyprctl reload`. That is why a
// full push also runs at Startup.warm and again on Hyprland's `configreloaded`
// event (SessionHyprland calls schedule()).
//
// Inert unless the session is Hyprland: on niri nothing is scheduled and no
// process is ever forked (NiriLook owns that side).
Singleton {
    id: root

    readonly property bool active: !Session.isNiri

    // Spacing of the user's own appearance.lua (gaps_in/out = 5). We only own
    // the on/off, so "on" restores the configured spacing and "off" flushes
    // windows against each other — same meaning as niri's gaps/{on,off}.kdl.
    readonly property int gapsOn: 5
    readonly property int gapsOff: 0

    // Both derived in Settings, so shell, niri and Hyprland cannot disagree.
    readonly property int windowCorner: Settings.windowCorner
    readonly property int windowBorder: Settings.border

    // Translucent (40%) accent vs solid: the same switch as every shell border.
    function alphaOf(base): string {
        return Settings.borderOpacity ? base : "ff";
    }

    // "rgba(RRGGBBAA)" — alpha LAST, which is the colour form Hyprland's Lua
    // config already uses (see matugen.lua). `alpha` is deliberately UNTYPED:
    // QML converts an omitted argument to the declared type, and for `: string`
    // `undefined` becomes the literal string "undefined" (the palette bug that
    // once made niri reject its config — qsnative's look.rs builds that side
    // now, so only `hyprctl eval` still carries the hazard).
    function rgbaOf(c: color, alpha): string {
        const h = v => Math.round(v * 255).toString(16).padStart(2, "0");
        const a = (alpha === undefined || alpha === null) ? "" : String(alpha);
        return "rgba(" + h(c.r) + h(c.g) + h(c.b) + a + ")";
    }

    readonly property string borderAlpha: root.alphaOf("66")

    // Lua number without float noise from the slider steps (0.15000000000000002).
    function num(v): string {
        return String(Math.round(Number(v) * 10000) / 10000);
    }

    // The whole config in ONE Lua call; its change signal is the trigger (the
    // equivalent of NiriLook.snapshot). Colour roles mirror NiriLook's palette:
    // focused window = primary, active on another output = secondary, inactive
    // = outline, urgent = error, shadow = Colors.shadow.
    readonly property string script: [
        "hl.config({",
        "  general = {",
        "    gaps_in = " + (Settings.niriGaps ? root.gapsOn : root.gapsOff) + ",",
        "    gaps_out = " + (Settings.niriGaps ? root.gapsOn : root.gapsOff) + ",",
        "    border_size = " + root.windowBorder + ",",
        "    col = {",
        "      active_border = \"" + root.rgbaOf(Colors.primary, root.borderAlpha) + "\",",
        "      inactive_border = \"" + root.rgbaOf(Colors.outline, root.borderAlpha) + "\"",
        "    },",
        "  },",
        "  group = {",
        "    col = {",
        "      border_active = \"" + root.rgbaOf(Colors.secondary, root.borderAlpha) + "\",",
        "      border_inactive = \"" + root.rgbaOf(Colors.outline, root.borderAlpha) + "\",",
        "      border_locked_active = \"" + root.rgbaOf(Colors.error, root.borderAlpha) + "\",",
        "      border_locked_inactive = \"" + root.rgbaOf(Colors.outline, root.borderAlpha) + "\"",
        "    },",
        "  },",
        "  decoration = {",
        "    rounding = " + root.windowCorner + ",",
        "    shadow = {",
        "      enabled = " + (Settings.shadowsEnabled ? "true" : "false") + ",",
        "      color = \"" + root.rgbaOf(Colors.shadow, root.alphaOf("a0")) + "\",",
        // softness/offset are the SAME Settings values niri and the shell
        // use; range is Hyprland's name for the shared softness. falloff,
        // scale and sharp are Hyprland-only.
        "      range = " + Settings.shadowSoftness + ",",
        "      render_power = " + Settings.hyprShadowRenderPower + ",",
        "      scale = " + root.num(Settings.hyprShadowScale) + ",",
        "      sharp = " + (Settings.hyprShadowSharp ? "true" : "false") + ",",
        "      offset = { " + root.num(Settings.shadowOffsetX) + ", "
            + root.num(Settings.shadowOffsetY) + " },",
        "    },",
        "    blur = {",
        "      enabled = " + (Settings.blurEnabled ? "true" : "false") + ",",
        // passes/noise/saturation are the SAME Settings values niri gets.
        // Hyprland's vibrancy only adds saturation, so the shared multiplier
        // contributes its excess above 1.
        "      size = " + Settings.hyprBlurSize + ",",
        "      passes = " + Settings.blurPasses + ",",
        "      noise = " + root.num(Settings.blurNoise) + ",",
        "      vibrancy = " + root.num(Settings.blurVibrancy) + ",",
        "      contrast = " + root.num(Settings.hyprBlurContrast) + ",",
        "      brightness = " + root.num(Settings.hyprBlurBrightness),
        "    }",
        "  },",
        "  animations = { enabled = " + (Settings.animationsEnabled ? "true" : "false") + " }",
        "})",
        ""
    ].join("\n")

    onScriptChanged: root.schedule()

    Connections {
        target: Startup

        function onWarmChanged() {
            if (Startup.warm)
                root.schedule();
        }
    }

    // ── write path ───────────────────────────────────────────────────────
    function schedule(): void {
        if (!root.active)
            return;
        pushTimer.restart();
    }

    function push(): void {
        if (!root.active)
            return;
        if (writer.running) {
            root._pending = true;
            return;
        }
        // "NaN" = a colour channel that was not resolved yet (Colors not read
        // from matugen.colors). hyprctl rejects the whole table, so keep the
        // live values instead of pushing garbage.
        if (root.script.indexOf("NaN") >= 0) {
            console.warn("HyprLook: unresolved colour, not pushing");
            return;
        }
        writer.command = ["hyprctl", "eval", root.script];
        writer.running = true;
    }

    property bool _pending: false

    Timer {
        id: pushTimer

        interval: 150
        repeat: false
        onTriggered: root.push()
    }

    Process {
        id: writer

        running: false
        // `hyprctl eval` exits non-zero and prints the Lua error on a bad
        // table, so surface it instead of silently keeping the old look.
        stderr: StdioCollector {
            onStreamFinished: {
                const t = this.text.trim();
                if (t !== "")
                    console.warn("HyprLook: " + t);
            }
        }
        onExited: {
            if (root._pending) {
                root._pending = false;
                root.push();
            }
        }
    }
}
