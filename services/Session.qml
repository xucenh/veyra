pragma Singleton

import QtQuick
import Quickshell

// Which compositor integration this shell runs against. Detected ONCE at
// startup from the environment (`NIRI_SOCKET`) and never re-evaluated:
// switching compositors requires a shell restart.
//
// This file is the ONLY place that decides which compositor module exists in
// the process. `ops` is loaded through a Loader with a STRING url, so exactly
// one of services/session/SessionHyprland.qml (`import Quickshell.Hyprland`) /
// SessionNiri.qml (`import Niri`) is ever compiled: the inactive compositor's
// QML module and plugin libraries are never loaded. A static import here (or
// an inline `Component {}` / `sourceComponent`, which compiles eagerly too)
// would pull BOTH in on every session.
//
// Consumers read the plain-data mirrors below and route ACTIONS through
// `ops` (null until the Loader finishes, so every caller must guard).
Singleton {
    id: root

    // niri exports NIRI_SOCKET to its children; Hyprland does not. Anything
    // else (including a plain Wayland/TTY session) keeps the Hyprland path,
    // matching the behaviour before session detection existed.
    readonly property bool isNiri: String(Quickshell.env("NIRI_SOCKET") || "").length > 0

    // dwl exposes neither an IPC socket nor a compositor signature; its session
    // wrapper exports the freedesktop identity instead
    // (XDG_CURRENT_DESKTOP=dwl, XDG_SESSION_DESKTOP=dwl). Match either, as a
    // colon-separated desktop list.
    readonly property bool isDwl: {
        const names = (String(Quickshell.env("XDG_CURRENT_DESKTOP") || "") + ":"
            + String(Quickshell.env("XDG_SESSION_DESKTOP") || "")).toLowerCase();
        return names.split(":").some(name => name.trim() === "dwl");
    }

    // Compositors that implement no focus-grab protocol (niri, dwl): a popup
    // dismisses itself through a full-surface layer-shell click catcher plus
    // exclusive keyboard focus on its own surface. Hyprland uses
    // HyprlandFocusGrab instead. Only these two paths exist.
    readonly property bool layerShellDismissal: root.isNiri || root.isDwl

    readonly property var ops: opsLoader.item

    // Name of the output holding the focused window/workspace ("" = unknown).
    // Replaces `Hyprland.focusedMonitor.name` for every compositor-agnostic
    // consumer (bar OSD routing, screenshot monitor capture, display default).
    readonly property string focusedOutputName: root.ops ? String(root.ops.focusedOutputName || "") : ""

    // Raw compositor keyboard-layout name (e.g. "English (US)"), mapped to a
    // short code by services/KeyboardLayout.qml.
    readonly property string keyboardLayoutName: root.ops ? String(root.ops.keyboardLayoutName || "") : ""

    Loader {
        id: opsLoader
        // Relative to this file, so the two session backends live in
        // services/session/ and are never registered as module types.
        source: root.isNiri ? "session/SessionNiri.qml" : "session/SessionHyprland.qml"
    }

    Component.onCompleted: console.log("session: "
        + (root.isNiri ? "niri" : (root.isDwl ? "dwl" : "hyprland")))
}
