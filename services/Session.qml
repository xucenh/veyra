pragma Singleton

import QtQuick
import Quickshell

// Which compositor integration this shell runs against. Detected ONCE at
// startup from the environment (`NIRI_SOCKET`) and never re-evaluated:
// switching compositors requires a shell restart.
//
// Deliberately independent of BOTH `Quickshell.Hyprland` and the `Niri` QML
// module — importing either here would load that plugin on every session,
// defeating the per-session backend gating (see components/Bar/Workspaces.qml,
// loaded through a string-URL Loader so the inactive module never compiles).
Singleton {
    id: root

    // niri exports NIRI_SOCKET to its children; Hyprland does not. Anything
    // else (including a plain Wayland/TTY session) keeps the Hyprland path,
    // matching the behaviour before session detection existed.
    readonly property bool isNiri: String(Quickshell.env("NIRI_SOCKET") || "").length > 0

    Component.onCompleted: console.log("session: " + (root.isNiri ? "niri" : "hyprland"))
}
