import QtQuick

import qs.services

// Session selector for the bar's workspace strip: loads EXACTLY ONE backend
// through a string URL (`source`), so the inactive compositor's QML module is
// never compiled and its plugin never loads. A static `import
// Quickshell.Hyprland` / `import Niri` here would pull both in on every
// session — that is the whole reason this indirection exists. dwl has no
// compositor module at all: its backend talks to `Dwl` (veyra relay).
//
// `Session` is resolved once at startup; swapping compositors needs a shell
// restart (settings are per-session anyway). Switching `source` destroys the
// old backend, cancelling its retry timer and IPC connection.
Loader {
    id: root

    required property int barHeight
    property var screen: null
    // Island mode renders the minimal dot strip (components/Island/
    // IslandWorkspaces.qml) instead of the bar's pill strip. Same backend, same
    // plain `entries`; only the visual switches.
    property bool minimal: false
    // Width the island grants the minimal strip (ignored by the bar visual).
    property real availableWidth: 0

    source: Session.isDwl ? "WorkspacesDwl.qml"
        : (Session.isNiri ? "WorkspacesNiri.qml" : "WorkspacesHyprland.qml")

    onLoaded: {
        // Bind (not assign) so the backend follows bar geometry/screen
        // changes — e.g. a bar rebuilt on a different monitor. The backend
        // props must NOT be `required`: `Loader.source` cannot initialize
        // required properties, and creation fails silently (status Error,
        // item null) when it finds one.
        root.item.screen = Qt.binding(() => root.screen);
        root.item.barHeight = Qt.binding(() => root.barHeight);
        root.item.minimal = Qt.binding(() => root.minimal);
        root.item.availableWidth = Qt.binding(() => root.availableWidth);
    }
}
