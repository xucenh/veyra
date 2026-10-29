pragma Singleton

import QtQuick
import Quickshell

// Registry of everything that can live in the bar. The bar itself loads these
// ON DEMAND (components/Bar/BarWidget.qml is a Loader keyed by `id`), so a
// widget that is not in one of the three zones is never instantiated at all —
// removing it from the bar frees the whole QML object, its timers, models and
// bindings, and adding it back compiles/creates it again.
//
// `file` is resolved relative to components/Bar/BarWidget.qml (the only place
// that instantiates these files), so keep the plain file name here.
// `panel`   = PopupHost panel the widget opens on click (empty = not clickable)
// `screen`  = widget takes the bar's screen
// `open`    = widget has an `open` bool bound to "its panel is showing"
// `hold`    = widget takes the taskbar focus-hold flag
// The flags exist so BarWidget binds exactly the properties a widget declares —
// never a dynamic one (assigning `open` to Clock would create a stray property).
Singleton {
    id: root

    readonly property var items: [
        { id: "workspaces", name: "workspaces", file: "Workspaces.qml", screen: true },
        { id: "media", name: "media player", file: "MediaTray.qml", panel: "media", open: true },
        { id: "taskbar", name: "taskbar", file: "Taskbar.qml", screen: true, hold: true },
        { id: "clock", name: "clock", file: "Clock.qml", panel: "calendar" },
        { id: "battery", name: "battery", file: "Battery.qml", panel: "power", open: true },
        { id: "network", name: "network", file: "NetworkTray.qml", panel: "network" },
        { id: "bluetooth", name: "bluetooth", file: "BluetoothTray.qml", panel: "bluetooth" },
        { id: "notifications", name: "notifications", file: "NotificationIcon.qml", panel: "notifications", open: true },
        { id: "keyboard", name: "keyboard layout", file: "KeyboardTray.qml" },
        { id: "tray", name: "tray icons", file: "TrayIcon.qml", panel: "tray", open: true }
    ]

    readonly property var ids: items.map(i => i.id)

    function entry(id) {
        for (const it of items)
            if (it.id === id)
                return it;
        return null;
    }

    function isKnown(id) { return entry(id) !== null; }
    function fileOf(id) { const e = entry(id); return e ? e.file : ""; }
    function panelOf(id) { const e = entry(id); return e && e.panel ? e.panel : ""; }
    function nameOf(id) { const e = entry(id); return e ? e.name : id; }
    function hasScreen(id) { const e = entry(id); return !!(e && e.screen); }
    function hasOpen(id) { const e = entry(id); return !!(e && e.open); }
    function hasHold(id) { const e = entry(id); return !!(e && e.hold); }
}
