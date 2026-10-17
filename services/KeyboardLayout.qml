pragma Singleton

import QtQuick
import Quickshell

// Live keyboard layout chip source, compositor-agnostic: the per-session
// backend (Session.ops) owns the polling / event wiring (hyprctl on Hyprland,
// the `Niri` plugin's KeyboardLayouts on niri) and pushes a raw layout NAME;
// this singleton maps it to a short code. English -> "en", Persian -> "pr".
Singleton {
    id: root

    readonly property string layout: root.map(Session.keyboardLayoutName)

    function map(raw: string): string {
        const name = String(raw || "").toLowerCase();
        if (name.indexOf("persian") >= 0 || name.indexOf("farsi") >= 0 || name.indexOf("iran") >= 0 || name.indexOf("ir") === 0)
            return "pr";
        if (name.indexOf("english") >= 0 || name.indexOf("us") === 0)
            return "en";
        return name === "" ? "en" : name.substring(0, 2);
    }

    // Cycle to the next configured layout (no-op when the backend has none).
    function cycle(): void {
        if (Session.ops)
            Session.ops.cycleLayout();
    }
}
