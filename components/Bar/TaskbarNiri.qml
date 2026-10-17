import QtQuick
import Quickshell

import Niri
import qs.services

// Taskbar backend for a niri session: plain-data window snapshot + action
// verbs for one bar. Loaded by Taskbar.qml only under a niri session, so the
// `Niri` module (and its plugin) is never compiled or loaded on Hyprland.
//
// Ordering mirrors the screen: tiled windows by (columnIndex, tileIndex) —
// niri's `pos_in_scrolling_layout` — so the scrolling layout reads
// left-to-right then top-to-bottom. Floating windows (niri reports
// columnIndex 0 for them) come after the tiled ones, by window id.
//
// Memory safety (the Hyprland crash class): `windows` is rebuilt as PLAIN
// scalars from `WindowModel.get(i)` on every event bump, and the action
// verbs re-read nothing — they pass the opaque string key back to niri as a
// number. No plugin object (Window/Workspace) is ever stored.
//
// The bump is DEFERRED through Qt.callLater: the plugin emits
// `rawEventReceived` BEFORE it applies the event to its models, so rebuilding
// synchronously would snapshot the previous state (the old Hyprland-era bug
// of a one-event lag). `Qt.callLater` coalesces the same function reference,
// so a burst of events costs one rebuild.
Item {
    id: root

    // Set by Taskbar.qml. Plain props, never `required`: see TaskbarHyprland.
    property var screen: null

    readonly property bool canFloat: true
    readonly property bool canPin: false

    property int stateRevision: 0

    function bump() {
        root.stateRevision++;
    }

    // niri reports Wayland output names, matching Quickshell.screens[].name.
    readonly property string monitorName: root.screen ? String(root.screen.name) : ""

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
    // shell runs. Cancelled on success and on destruction — the Loader in
    // Taskbar.qml destroys this whole backend on a session swap.
    Timer {
        id: retryTimer
        interval: 1500
        repeat: false
        onTriggered: niri.connect()
    }

    Component.onDestruction: retryTimer.stop()

    property Connections eventConn: Connections {
        target: niri
        function onRawEventReceived(event) {
            Qt.callLater(root.bump);
        }
    }

    property Connections connectedConn: Connections {
        target: niri
        function onConnected() {
            Qt.callLater(root.bump);
        }
    }

    property Connections windowCountConn: Connections {
        target: niri.windows
        function onCountChanged() {
            Qt.callLater(root.bump);
        }
    }

    function iconOf(appId, fallback): string {
        const entry = DesktopEntries.heuristicLookup(appId);
        if (entry && entry.icon) {
            const p = Quickshell.iconPath(entry.icon, true);
            if (p)
                return p;
        }
        const raw = String(fallback || "");
        if (raw === "")
            return "";
        return raw.charAt(0) === "/" ? raw : Quickshell.iconPath(raw, true);
    }

    function actionsOf(entry): var {
        const acts = entry && entry.actions ? entry.actions : [];
        const out = [];
        for (let i = 0; i < acts.length; i++)
            out.push({
                name: acts[i].name || "",
                execString: acts[i].execString || "",
                icon: acts[i].icon || ""
            });
        return out;
    }

    readonly property var windows: {
        stateRevision;
        const out = [];
        const model = niri.windows;
        const wsModel = niri.workspaces;
        if (!model || !wsModel || root.monitorName === "")
            return out;
        // Only the workspace niri currently has ACTIVE on this output shows
        // windows. `isFocused` would be wrong: the bar must keep listing the
        // windows of its own output while another output holds focus.
        const activeWs = {};
        let any = false;
        for (let i = 0; i < wsModel.count; i++) {
            const ws = wsModel.get(i);
            if (ws && ws.isActive && String(ws.output || "") === root.monitorName) {
                activeWs[String(ws.id)] = true;
                any = true;
            }
        }
        if (!any)
            return out;
        const count = model.count;
        for (let i = 0; i < count; i++) {
            const w = model.get(i);
            if (!w || !activeWs[String(w.workspaceId)])
                continue;
            const appId = String(w.appId || "");
            const entry = DesktopEntries.heuristicLookup(appId);
            const title = String(w.title || "");
            out.push({
                key: String(w.id),
                floating: !!w.isFloating,
                // niri's scrolling-layout position; 0 for floating windows.
                col: +w.columnIndex || 0,
                tile: +w.tileIndex || 0,
                id: +w.id || 0,
                icon: root.iconOf(appId, w.iconPath),
                active: !!w.isFocused,
                urgent: !!w.isUrgent,
                title: title,
                initial: (title !== "" ? title : "?").charAt(0).toUpperCase(),
                winClass: appId,
                pinned: false,
                actions: root.actionsOf(entry),
                runInTerminal: entry ? !!entry.runInTerminal : false,
                workingDirectory: entry ? String(entry.workingDirectory || "") : ""
            });
        }
        out.sort((a, b) => {
            if (a.floating !== b.floating)
                return a.floating ? 1 : -1;
            return a.col - b.col || a.tile - b.tile || a.id - b.id;
        });
        return out;
    }

    function focusKey(key: string): void {
        if (key === "")
            return;
        const r = niri.focusWindow(Number(key));
        if (r && !r.ok)
            console.log("niri: focus window failed: " + r.error);
    }

    function closeKey(key: string): void {
        if (key === "")
            return;
        const r = niri.closeWindow(Number(key));
        if (r && !r.ok)
            console.log("niri: close window failed: " + r.error);
    }

    // niri's toggle-window-floating acts on the FOCUSED window only, and the
    // plugin exposes no floating action, so float = focus, then the raw
    // action (same JSON shape as the plugin's own toggleOverview()).
    function floatKey(key: string): void {
        if (key === "")
            return;
        const f = niri.focusWindow(Number(key));
        if (f && !f.ok) {
            console.log("niri: focus window failed: " + f.error);
            return;
        }
        const r = niri.sendRawAction({
            "ToggleWindowFloating": {}
        });
        if (r && !r.ok)
            console.log("niri: toggle floating failed: " + r.error);
    }

    // niri has no pinning (no sticky window concept): the strip reports
    // canPin false, so the menu never offers it.
    function pinKey(key: string): void {
    }

    Component.onCompleted: {
        if (typeof niri.windows.get !== "function")
            console.log("niri: WindowModel.get() missing — apply patches/qml-niri-windowmodel-get.patch to qml-niri and reinstall libNiri.so");
    }
}
