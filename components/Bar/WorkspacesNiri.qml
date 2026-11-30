import QtQuick

import qs.services
import qs.components.Island

// Niri workspace data for one bar, projected into plain `entries` for the
// compositor-agnostic WorkspaceStrip. Loaded only under a niri session (see
// Workspaces.qml) and it does NOT import `Niri`: the one shared connection
// lives in SessionNiri (`Session.ops.connection`), so a bar costs no socket.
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
    // Island mode: same plain `entries`, minimal dot visual (see Workspaces.qml).
    property bool minimal: false
    property real availableWidth: 0

    implicitWidth: stripLoader.item ? stripLoader.item.implicitWidth : 0
    implicitHeight: stripLoader.item ? stripLoader.item.implicitHeight : root.barHeight

    // niri reports Wayland output names, matching Quickshell.screens[].name.
    readonly property string monitorName: root.screen ? String(root.screen.name) : ""

    // Connection-level state only; `entries` below is the UI state.
    property int stateRevision: 0

    // The bump is DEFERRED through Qt.callLater (same rule as TaskbarNiri):
    // the plugin emits `rawEventReceived` BEFORE it applies the event to its
    // workspace model, so rebuilding synchronously snapshots the PREVIOUS
    // rows. `entries` has no binding on the model rows themselves (they are
    // read through `get()`), so nothing would re-evaluate afterwards and the
    // strip would sit one event behind. Most visible in the overview, where a
    // workspace switch emits a single `WorkspaceActivated` and no follow-up
    // event to correct it. `Qt.callLater` coalesces the same function, so a
    // burst of events costs one rebuild.
    function bump() {
        root.stateRevision++;
    }

    // Shared connection owned by SessionNiri (see services/Session.qml): the
    // whole shell keeps ONE niri socket, not one per bar. Null until the
    // session backend is loaded, so the bindings below guard it.
    readonly property var niri: Session.ops ? Session.ops.connection : null

    Connections {
        target: root.niri
        function onRawEventReceived(event) {
            Qt.callLater(root.bump);
        }
    }

    Connections {
        target: root.niri
        function onConnected() {
            Qt.callLater(root.bump);
        }
    }

    Connections {
        target: root.niri ? root.niri.workspaces : null
        function onCountChanged() {
            Qt.callLater(root.bump);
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
        if (!root.niri)
            return out;
        const model = root.niri.workspaces;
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
        if (!root.niri)
            return;
        const model = root.niri.workspaces;
        // Gone since the snapshot (workspace closed, output moved): no-op.
        if (!model || model.indexOfId(key) < 0)
            return;
        const result = root.niri.focusWorkspaceById(key);
        if (result && !result.ok)
            console.log("niri: focus workspace failed: " + result.error);
    }

    // One visual at a time: the bar's pill strip or the island's minimal dots,
    // both driven by the SAME `entries` and click handler.
    Loader {
        id: stripLoader
        sourceComponent: root.minimal ? islandStripComponent : barStripComponent
    }

    Component {
        id: barStripComponent
        WorkspaceStrip {
            barHeight: root.barHeight
            entries: root.entries
            onActivated: (key) => root.activate(key)
        }
    }

    Component {
        id: islandStripComponent
        IslandWorkspaces {
            barHeight: root.barHeight
            entries: root.entries
            availableWidth: root.availableWidth
            onActivated: (key) => root.activate(key)
        }
    }
}
