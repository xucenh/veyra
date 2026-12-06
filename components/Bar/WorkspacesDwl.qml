import QtQuick

import qs.services
import qs.components.Island

// dwl tag data for one bar, projected into plain `entries` for the
// compositor-agnostic WorkspaceStrip. Loaded only under a dwl session (see
// Workspaces.qml); unlike the other backends it imports no compositor module
// because dwl has none — the state is relayed by veyra (services/Dwl.qml).
//
// Visibility matches WorkspacesHyprland: an occupied tag renders, plus the
// monitor's visible tag even when it is empty. Empty, unselected tags are
// hidden (switch to them with the compositor's Super+N bindings).
//   active    the monitor's visible tag (bit set in dwl's `sel` mask)
//   focused   active on the keyboard-focused output (`selmon`)
//   urgent    a window on the tag is urgent (`urg`)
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

    // dwl reports wlr_output names, matching Quickshell.screens[].name.
    readonly property string monitorName: root.screen ? String(root.screen.name) : ""

    // Null until the first veyra push (or cached connect-time snapshot).
    readonly property var mon: {
        if (root.monitorName === "")
            return null;
        const m = Dwl.monitors[root.monitorName];
        return m ? m : null;
    }

    // Occupied tags + the visible one, in tag order (Hyprland's rule).
    readonly property var entries: {
        const m = root.mon;
        const out = [];
        if (!m)
            return out;
        const count = Math.max(1, Dwl.tagCount);
        const sel = Number(m.sel) || 0;
        const occ = Number(m.occ) || 0;
        const urg = Number(m.urg) || 0;
        for (let i = 1; i <= count; i++) {
            const bit = 1 << (i - 1);
            const active = (sel & bit) !== 0;
            const occupied = (occ & bit) !== 0;
            if (!occupied && !active)
                continue;
            out.push({
                key: i,
                label: String(i),
                active: active,
                focused: active && !!m.selmon,
                urgent: (urg & bit) !== 0,
                wide: false,
                fitLabel: false,
                intro: false
            });
        }
        return out;
    }

    function activate(key: var): void {
        const tag = Number(key);
        if (!tag || root.monitorName === "")
            return;
        Dwl.view(root.monitorName, tag);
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
