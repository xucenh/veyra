pragma Singleton

import QtQuick
import Quickshell

// Registry of the panels that may open INSIDE the dynamic island instead of the
// bar's shared popup host. Same role as services/BarWidgets.qml for the bar:
// the island host (components/Island/IslandHost.qml) is data-driven from this
// list, so putting a panel in the island is ONE row here — never an edit in the
// host itself.
//
// `file` is resolved relative to IslandHost.qml (the only place that loads
// these), so paths start from components/Island/. Keep the plain file name for
// panels that live next to the host.
//
// A panel listed here must follow the PopupHost content contract:
//   host          back-pointer (close()/suspendGrab())
//   barHeight     pushed by the host
//   active        true while it is the shown island panel
//   contentWidth/contentHeight   size the shell reads
//   focusFirst()  keyboard focus entry
Singleton {
    id: root

    readonly property var items: [
        { id: "launcher", name: "launcher", file: "../Popups/LauncherPanel.qml" }
    ]

    readonly property var ids: items.map(i => i.id)

    function entry(id) {
        for (const it of items)
            if (it.id === id)
                return it;
        return null;
    }

    function has(id) { return entry(id) !== null; }
    function fileOf(id) { const e = entry(id); return e ? e.file : ""; }
    function nameOf(id) { const e = entry(id); return e ? e.name : id; }
}
