import QtQuick

import Niri
import qs.services

// Niri workspace data for one bar: one `Niri` IPC connection, projected into
// plain `entries` for the compositor-agnostic WorkspaceStrip. Loaded only
// under a niri session (see Workspaces.qml), so the `Niri` QML module is never
// compiled on Hyprland (and vice versa).
//
// Memory-safety contract (same as the Hyprland backend / Taskbar): the strip
// never touches plugin objects. `entries` is rebuilt as PLAIN data on every
// workspace/focus event and the click handler re-validates the workspace id
// against the live model before dispatching, so a stale id is a no-op.
Item {
    id: root

    // NOT `required`: a component loaded through `Loader.source` cannot have
    // its required properties initialized (creation fails, item = null), so
    // the geometry comes in as a plain property the Loader binds afterwards.
    property int barHeight: Settings.barHeight
    property var screen: null

    implicitWidth: strip.implicitWidth
    implicitHeight: strip.implicitHeight

    // niri reports Wayland output names, matching Quickshell.screens[].name.
    readonly property string monitorName: root.screen ? String(root.screen.name) : ""

    // Connection-level state only; `entries` below is the UI state.
    property int stateRevision: 0

    Niri {
        id: niri

        Component.onCompleted: connect()

        onConnected: retryTimer.stop()
        onDisconnected: retryTimer.restart()
        onErrorOccurred: (error) => {
            console.log("niri: " + error);
            retryTimer.restart();
        }
    }

    // Single-shot retry: niri may not be up yet (or may restart) while the
    // shell runs. Cancelled on success and on destruction/deactivation — the
    // Loader in Workspaces.qml destroys this whole backend on a session swap,
    // so no timer survives a backend that is gone.
    Timer {
        id: retryTimer
        interval: 1500
        repeat: false
        onTriggered: niri.connect()
    }

    Component.onDestruction: retryTimer.stop()

    Connections {
        target: niri
        function onRawEventReceived(event) {
            root.stateRevision++;
        }
    }

    Connections {
        target: niri
        function onConnected() {
            root.stateRevision++;
        }
    }

    Connections {
        target: niri.workspaces
        function onCountChanged() {
            root.stateRevision++;
        }
    }

    // Plain data snapshot, in niri's own order (the model already sorts by
    // output then index). Every existing workspace of THIS output renders,
    // including empty ones; workspaces assigned to no output are excluded.
    // Labels: the workspace name when set, else the index exactly as niri
    // reports it (never assumed 0- or 1-based). `isActive` = this output's
    // visible workspace (one pill), `isFocused` = it also has keyboard focus
    // (pill colour: primary vs secondary).
    readonly property var entries: {
        stateRevision;
        const out = [];
        const model = niri.workspaces;
        if (!model)
            return out;
        const count = model.count;
        for (let i = 0; i < count; i++) {
            const ws = model.get(i);
            if (!ws || !ws.output || String(ws.output) !== root.monitorName)
                continue;
            const named = ws.name !== undefined && ws.name !== null && String(ws.name) !== "";
            out.push({
                key: ws.id,
                label: named ? String(ws.name) : String(ws.index),
                // Exactly one pill per monitor: `isActive` = this output's
                // visible workspace. Colour follows focus: `isFocused` = it also
                // holds keyboard focus (primary), else secondary (a monitor that
                // is not focused still shows which workspace it displays).
                active: !!ws.isActive,
                focused: !!ws.isFocused,
                urgent: !!ws.isUrgent,
                wide: false,
                fitLabel: true,
                intro: false
            });
        }
        return out;
    }

    function activate(key: var) {
        const model = niri.workspaces;
        // Gone since the snapshot (workspace closed, output moved): no-op.
        if (!model || model.indexOfId(key) < 0)
            return;
        const result = niri.focusWorkspaceById(key);
        if (result && !result.ok)
            console.log("niri: focus workspace failed: " + result.error);
    }

    WorkspaceStrip {
        id: strip
        anchors.fill: parent
        barHeight: root.barHeight
        entries: root.entries
        onActivated: (key) => root.activate(key)
    }
}
