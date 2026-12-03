pragma Singleton

import QtQuick
import Quickshell

// Registry of the panels that may open INSIDE the dynamic island instead of the
// bar's shared popup host. Same role as services/BarWidgets.qml for the bar:
// the island surface (components/Island/IslandSurface.qml) is data-driven from
// this list, so putting a panel in the island is ONE row here — never an edit
// in the host itself.
//
// `file` is resolved relative to IslandSurface.qml (the only place that loads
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
        { id: "launcher", name: "launcher", file: "../Popups/LauncherPanel.qml" },
        { id: "clipboard", name: "clipboard", file: "../Popups/ClipboardPanel.qml" },
        { id: "media", name: "media player", file: "../Popups/MediaPanel.qml" },
        { id: "network", name: "network", file: "../Popups/NetworkPanel.qml" },
        { id: "bluetooth", name: "bluetooth", file: "../Popups/BluetoothPanel.qml" },
        { id: "tray", name: "tray", file: "../Popups/TrayPanel.qml" },
        { id: "calendar", name: "calendar", file: "../Popups/CalendarPanel.qml" },
        { id: "wallpapers", name: "wallpapers", file: "../Popups/WallpaperPanel.qml" },
        { id: "notifications", name: "notifications", file: "../Popups/NotificationPanel.qml" },
        { id: "power", name: "power", file: "../Popups/PowerPanel.qml" },
        { id: "controlcenter", name: "control center", file: "../Popups/ControlCenterPanel.qml" },
        { id: "nightlight", name: "night light", file: "../Popups/NightLightPanel.qml" },
        { id: "display", name: "display", file: "../Popups/DisplayPanel.qml" },
        { id: "agents", name: "agents", file: "../Popups/AgentsPanel.qml" }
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
