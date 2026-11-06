pragma Singleton

import QtQuick
import Quickshell
import qs.services

// kitty terminal look — front end.
//
// The shell owns ONE kitty setting: background opacity, unified with the shell
// transparency. `Settings.surfaceOpacity` is exactly the alpha the bar and
// panels use (1.0 while transparency is off), so kitty never drifts from the
// shell's surfaces.
//
// The files and the reload live in qsnative (qsnative/src/kitty.rs, op
// `kitty.push`): it rewrites ~/.config/kitty/quickshell.conf, makes sure
// kitty.conf ends with `include quickshell.conf`, and signals running kitty
// processes with SIGUSR1. kitty does NOT watch included files, so the reload
// is the only thing that makes a change visible without a restart.
//
// A full push also happens on `Startup.warm` so a hand-edited settings.json
// lands in kitty at boot, exactly like NiriLook.
Singleton {
    id: root

    readonly property real opacity: Settings.surfaceOpacity

    // Recomputed whenever the transparency switch/level changes; its change
    // signal is the trigger.
    readonly property var snapshot: [root.opacity]

    onSnapshotChanged: root.schedule()

    Connections {
        target: Startup

        function onWarmChanged() {
            if (Startup.warm)
                root.schedule();
        }
    }

    // ── write path ───────────────────────────────────────────────────────
    // Debounced: the transparency slider emits on every step and each push
    // reloads every kitty window. One write per settled value.
    function schedule(): void {
        pushTimer.restart();
    }

    function push(): void {
        Store.rpc("kitty.push", { opacity: root.opacity });
    }

    Timer {
        id: pushTimer

        interval: 250
        repeat: false
        onTriggered: root.push()
    }
}
