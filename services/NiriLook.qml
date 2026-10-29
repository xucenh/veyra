pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Owner of niri's look toggles AND of niri's whole palette (every colour niri
// draws comes from here now — shared.kdl includes the generated
// `quickshell-colors.kdl`, not matugen.kdl). Each toggle in ~/.config/niri is
// a folder with
// the variants (`on.kdl`/`off.kdl`, `tab-indicator/{floating,sticky}.kdl`) plus
// an `active.kdl` that picks one:
//
//     include "<variant>.kdl"
//
// Quickshell is the single writer: the Settings booleans below are the source
// of truth, and every change rewrites the matching `active.kdl`. niri's config
// watcher sees the include change and reloads by itself — no `niri msg`, no
// session restart, no state file to drift.
//
// Shadow behaves like every other knob; the POWER MODES are what turn it off
// (power-saver and ultra performance set Settings.shadowsEnabled false, and
// never restore it) — not this service.
//
// Writes are debounced and batched into ONE `sh` fork (one redirect per knob
// plus the border width and the palette), and
// a full push also happens on `Startup.warm` so a hand-edited settings.json
// lands in niri at boot.
Singleton {
    id: root

    readonly property string dir: (Quickshell.env("XDG_CONFIG_HOME")
        || (Quickshell.env("HOME") || "") + "/.config") + "/niri"

    // folder, variant when the toggle is ON, variant when it is OFF.
    // Only the genuinely niri-only knobs are toggles here. Shadow and animations
    // are the shell's own switches (mapped below), and corners/border are VALUE
    // knobs written from Settings.effectiveRoundness / Settings.border.
    // focus-ring/active.kdl and tab-indicator/active.kdl are NOT managed (left
    // exactly as they are on disk — no UI option for them).
    readonly property var toggles: [
        { folder: "gaps", on: "on", off: "off" },
        { folder: "shadow", on: "on", off: "off" },
        { folder: "blur", on: "on", off: "off" },
        { folder: "animations", on: "on", off: "off" }
    ]

    function valueOf(index: int): bool {
        switch (index) {
        case 0: return Settings.niriGaps;
        // Same flag as the shell shadows: one switch for the whole desktop.
        case 1: return Settings.shadowsEnabled;
        case 2: return Settings.niriBlur;
        // Same flag as the shell animations: one switch for the whole desktop.
        default: return Settings.animationsEnabled;
        }
    }

    // Recomputed whenever any toggle changes; its change signal is the trigger.
    // The corner RADIUS is part of it: niri cannot compute a radius, so the
    // roundness slider has to re-push `corners/active.kdl` as well.
    readonly property var snapshot: [root.valueOf(0), root.valueOf(1),
        root.valueOf(2), root.valueOf(3), root.niriCornerRadius,
        root.niriBorderWidth, root.borderAlpha, root.niriColors]

    // ── window corner radius ─────────────────────────────────────────────
    // The SAME knob as every shell radius (`Radii`): `Settings.roundness`, not
    // a separate niri setting. `cornerBase` is the designed radius at 100%
    // (matches corners/on.kdl), so the bar pill at the default 36 px bar height
    // (18) and the window corners agree.
    readonly property real cornerBase: 18
    readonly property int niriCornerRadius:
        Math.round(root.cornerBase * Settings.effectiveRoundness)

    // ── window border WIDTH ──────────────────────────────────────────────
    // The SAME width as the shell's bar/panel hairline (one border setting for
    // the whole desktop); the palette below supplies the colours.
    readonly property int niriBorderWidth: Settings.border

    // ── niri palette ─────────────────────────────────────────────────────
    // EVERY colour niri draws is generated here into
    // ~/.config/niri/quickshell-colors.kdl, which shared.kdl includes (the
    // matugen include is gone). Same colour roles the shell uses, so windows,
    // focus borders, tabs, shadows and the overview all follow matugen.colors
    // through the shell's Colors singleton — one source, no drift.
    // Settings.borderOpacity applies to EVERY translucent niri colour, not just
    // the borders: opacity ON keeps the designed alpha, OFF makes it solid.
    function alphaOf(base: string): string {
        return Settings.borderOpacity ? base : "ff";
    }

    // Border alpha (40% by design).
    readonly property string borderAlpha: root.alphaOf("66")

    // NOTE: the alpha parameter is deliberately UNTYPED. QML converts omitted
    // arguments to the declared type, and `undefined` becomes the literal string
    // "undefined" for a `: string` parameter — that produced
    // `from="#653e00undefined"` and niri refused the whole config.
    function hexOf(c: color, alpha): string {
        const h = v => Math.round(v * 255).toString(16).padStart(2, "0");
        const a = (alpha === undefined || alpha === null) ? "" : String(alpha);
        return "#" + h(c.r) + h(c.g) + h(c.b) + a;
    }

    readonly property string niriColors: [
        "// generated by quickshell (services/NiriLook.qml) from matugen.colors.",
        "// Do not edit: rewritten on every colour/toggle change and at startup.",
        "",
        "// Keyboard-focused window carries the accent; layout.border.active-color",
        "// below covers the active window of the OTHER outputs.",
        "window-rule {",
        "    match is-focused=true",
        "    border {",
        "        active-color \"" + root.hexOf(Colors.primary, root.borderAlpha) + "\"",
        "    }",
        "}",
        "",
        "layout {",
        "    border {",
        "        active-color   \"" + root.hexOf(Colors.secondary, root.borderAlpha) + "\"",
        "        inactive-color \"" + root.hexOf(Colors.outline, root.borderAlpha) + "\"",
        "        urgent-color   \"" + root.hexOf(Colors.error, root.borderAlpha) + "\"",
        "    }",
        "",
        "    shadow {",
        "        color \"" + root.hexOf(Colors.shadow, root.alphaOf("a0")) + "\"",
        "        inactive-color \"" + root.hexOf(Colors.shadow, root.alphaOf("10")) + "\"",
        "    }",
        "",
        "    // niri has no shadow for tabs, so the elevation is faked with a",
        "    // light -> dark bevel per tab, darkest end toward the window.",
        "    tab-indicator {",
        "        active-gradient   from=\"" + root.hexOf(Colors.primary)
            + "\" to=\"" + root.hexOf(Colors.tertiary) + "\" angle=90",
        "        inactive-gradient from=\"" + root.hexOf(Colors.primary_container)
            + "\" to=\"" + root.hexOf(Colors.primary_container) + "\" angle=10",
        "        urgent-gradient   from=\"" + root.hexOf(Colors.error)
            + "\" to=\"" + root.hexOf(Colors.error_container) + "\" angle=90",
        "    }",
        "",
        "    insert-hint {",
        "        color \"" + root.hexOf(Colors.primary, root.alphaOf("80")) + "\"",
        "    }",
        "}",
        "",
        "overview {",
        "    backdrop-color \"" + root.hexOf(Colors.primary_container) + "\"",
        "}",
        "",
        "recent-windows {",
        "    highlight {",
        "        active-color \"" + root.hexOf(Colors.primary) + "\"",
        "        urgent-color \"" + root.hexOf(Colors.error) + "\"",
        "    }",
        "}",
        ""
    ].join("\n")

    onSnapshotChanged: root.schedule()

    // Colour-only changes are easy to lose from a binding chain; make the
    // opacity toggle an explicit trigger.
    Connections {
        target: Settings

        function onBorderOpacityChanged() {
            root.schedule();
        }
    }

    Connections {
        target: Startup

        function onWarmChanged() {
            if (Startup.warm)
                root.schedule();
        }
    }

    // ── presets ──────────────────────────────────────────────────────────
    // "square" = the flush look the decoration profile asks for: no gaps, sticky
    // tabs, border only. "rounded" = gapped with floating tabs.
    // Corners are NOT part of the preset: the RADIUS is Settings.roundness (the
    // shell's shape slider) and 0 already means square, so keeping the toggle
    // here would make the slider dead for niri windows — the shell and the
    // compositor must stay one knob.
    function applyPreset(name: string): void {
        const square = name === "square";
        Settings.niriGaps = !square;
        Settings.schedulePersist();
    }

    // ── write path ───────────────────────────────────────────────────────
    function schedule(): void {
        pushTimer.restart();
    }

    function push(): void {
        if (writer.running) {
            root._pending = true;
            return;
        }
        let parts = [];
        for (let i = 0; i < root.toggles.length; i++) {
            const t = root.toggles[i];
            const on = root.valueOf(i);
            const dir = root.dir + "/" + t.folder;
            // Both words come from the table above: no quoting hazards. The two
            // VALUE knobs (corner radius, border width) are written after the
            // loop, into on.kdl, with active.kdl still just picking a variant.
            parts.push("printf 'include \"" + (on ? t.on : t.off)
                + ".kdl\"\n' > " + dir + "/active.kdl");
        }
        // Window corners: radius = effectiveRoundness * 18, the same knob the
        // shell's Radii use (0 => square, exactly like corners/off.kdl).
        const cornerDir = root.dir + "/corners";
        if (root.niriCornerRadius > 0) {
            parts.push("printf '" + "// generated by quickshell (services/NiriLook.qml): "
                + "radius = effectiveRoundness * " + root.cornerBase
                + "\nwindow-rule {\n    geometry-corner-radius "
                + root.niriCornerRadius + "\n}\n"
                + "' > " + cornerDir + "/on.kdl");
            parts.push("printf 'include \"on.kdl\"\n' > " + cornerDir + "/active.kdl");
        } else {
            parts.push("printf 'include \"off.kdl\"\n' > " + cornerDir + "/active.kdl");
        }
        // Window border: same width as the shell's hairline, so this file is
        // regenerated from Settings.border (not a toggle).
        const borderDir = root.dir + "/border";
        if (root.niriBorderWidth > 0) {
            parts.push("printf '" + "// generated by quickshell (services/NiriLook.qml): "
                + "width = Settings.border\nlayout {\n    border {\n        on\n"
                + "        width " + root.niriBorderWidth + "\n    }\n}\n"
                + "' > " + borderDir + "/on.kdl");
            parts.push("printf 'include \"on.kdl\"\n' > " + borderDir + "/active.kdl");
        } else {
            parts.push("printf 'include \"off.kdl\"\n' > " + borderDir + "/active.kdl");
        }
        // The whole palette, in one file (shared.kdl includes it). Same fork.
        // Guard: an "undefined" in here means a malformed colour and niri would
        // reject the WHOLE config (it fails to load and silently falls back),
        // so never write a broken palette — keep the previous file instead.
        if (root.niriColors.indexOf("undefined") < 0) {
            parts.push("printf '%s' '" + root.niriColors + "' > "
                + root.dir + "/quickshell-colors.kdl");
        } else {
            console.warn("NiriLook: palette contains 'undefined', not writing");
        }
        writer.command = ["sh", "-c", parts.join(" && ")];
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
        onExited: {
            if (root._pending) {
                root._pending = false;
                root.push();
            }
        }
    }
}
