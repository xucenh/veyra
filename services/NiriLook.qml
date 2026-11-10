pragma Singleton

import QtQuick
import Quickshell
import qs.services

// niri's look toggles and its whole palette — front end.
//
// Every colour niri draws comes from the generated `quickshell-colors.kdl`
// (shared.kdl includes it, matugen.kdl is no longer included). Each toggle in
// ~/.config/niri is a folder with variants (`on.kdl`/`off.kdl`) plus an
// `active.kdl` that picks one:
//
//     include "<variant>.kdl"
//
// The files, their KDL and the colour alphas are built and written by qsnative
// (qsnative/src/look.rs, op `look.push`): this file only says what the user
// chose. That deleted a `sh -c "printf … && printf …"` fork per debounced
// change, and with it the `"undefined"` palette — a bad colour is now a refused
// write instead of a niri config that fails to load and silently falls back.
//
// Quickshell is still the single writer: the Settings booleans are the source of
// truth, niri's watcher reloads on the include change — no `niri msg`, no state
// file to drift. Shadow behaves like every other knob; appearance PROFILES are
// what turn it off, not this service.
//
// The generated colours file also carries a `layer-rule` for the shell's layer
// surfaces (`quickshell-bar` / `quickshell-popups`, which toasts share) that
// turns their client-requested blur non-xray: niri defaults to xray blur, which
// shows the wallpaper instead of the window actually behind the bar/panel. The
// rule only exists while the unified blur toggle is on.
//
// A full push also happens on `Startup.warm` so a hand-edited settings.json
// lands in niri at boot.
Singleton {
    id: root

    // ── what the user chose ──────────────────────────────────────────────
    readonly property var toggles: ({
        gaps: Settings.niriGaps,
        // Same flag as the shell shadows: one switch for the whole desktop.
        shadow: Settings.shadowsEnabled,
        blur: Settings.blurEnabled,
        // Same flag as the shell animations: one switch for the whole desktop.
        animations: Settings.animationsEnabled
    })

    // Blur tuning shared with services/HyprLook.qml: passes/noise/saturation
    // are one value on both compositors, offset is niri-only. qsnative writes
    // these into blur/on.kdl; the blur toggle above still picks on/off.
    readonly property var blur: ({
        passes: Settings.blurPasses,
        offset: Settings.niriBlurOffset,
        noise: Settings.blurNoise,
        saturation: Settings.blurSaturation
    })

    // Shadow tuning shared with services/HyprLook.qml (softness/offset) and
    // the shell's RectangularShadow (softness/spread/offset). `behindWindow`
    // is niri-only. qsnative writes these into shadow/on.kdl; the shadow toggle
    // above still picks on/off.
    readonly property var shadow: ({
        softness: Settings.shadowSoftness,
        spread: Settings.shadowSpread,
        offsetX: Settings.shadowOffsetX,
        offsetY: Settings.shadowOffsetY,
        behindWindow: Settings.niriShadowBehindWindow
    })

    // Window corners: the SAME knob as every shell radius (`Radii`), 0 => square
    // (corners/off.kdl). Border width: the same width as the shell's hairline.
    readonly property int cornerRadius: Settings.windowCorner
    readonly property int borderWidth: Settings.border

    // Colour roles mirror the shell's, as QML `color.toString()` (`#rrggbb`).
    // niri's side owns alpha: only the shape of the value is agreed here.
    readonly property var palette: ({
        primary: Colors.primary.toString(),
        secondary: Colors.secondary.toString(),
        outline: Colors.outline.toString(),
        error: Colors.error.toString(),
        shadow: Colors.shadow.toString(),
        tertiary: Colors.tertiary.toString(),
        primaryContainer: Colors.primary_container.toString(),
        errorContainer: Colors.error_container.toString()
    })

    // Recomputed whenever a toggle, a value or a colour changes; its change
    // signal is the trigger.
    readonly property var snapshot: [root.toggles, root.blur, root.shadow,
        root.cornerRadius, root.borderWidth, root.palette]

    onSnapshotChanged: root.schedule()

    // Colour-only changes are easy to lose from a binding chain; make the
    // opacity toggle an explicit trigger (it selects translucent vs solid).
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

    // ── write path ───────────────────────────────────────────────────────
    // Debounced, then one socket round trip. qsnative refuses the push when this
    // is not a niri session (no NIRI_SOCKET), so no compositor that is not
    // running is ever written.
    function schedule(): void {
        pushTimer.restart();
    }

    function push(): void {
        Store.rpc("look.push", {
            toggles: root.toggles,
            blur: root.blur,
            shadow: root.shadow,
            cornerRadius: root.cornerRadius,
            borderWidth: root.borderWidth,
            opacity: Settings.borderOpacity,
            palette: root.palette
        });
    }

    Timer {
        id: pushTimer

        interval: 150
        repeat: false
        onTriggered: root.push()
    }
}
