import QtQuick
import Quickshell
import qs.services

// Shared popup surface: ONE layer-shell window per bar hosting every
// user-toggled panel. Opening a panel while another is open swaps the content
// inside the same surface — no destroy/recreate, no focus-grab fight — with
// the shell easing to the new width/height and a content crossfade.
// The surface spans the full screen width (base left+right anchors) and never
// moves; the shell glides between seats QML-side (shellShiftX), so swaps cost
// zero compositor repositions and nothing is ever clipped by our own surface.
// `mask` clips input to the shell so the rest is click-through.
//
// Lifecycle: Panels.current (services/Panels.qml) is the single source of
// truth; shell.qml routes it to the focused bar's host. Panel content is
// created ON FIRST OPEN and kept alive afterwards (one Loader per panel), so
// opening keeps search text, scroll position and mode, while startup only
// compiles the bar itself instead of all thirteen panels on every monitor.
// (Thirteen eagerly built panels per bar was the biggest part of the
// battery-limited first-frame delay.) Each content exposes:
//   contentWidth/contentHeight  size the host reads for the shell
//   active: bool                driven by the host (replaces PopupBase.isOpen)
//   host                        back-pointer for close()/openPanel()/suspendGrab()
//   focusFirst()                keyboard focus entry (Qt.callLater-safe)
PopupBase {
    id: root

    // Explicit window-local center for openAt-style opens (-1 = automatic:
    // anchor item center, else bar center). Plain opens reset it.
    property real pendingX: -1

    // Currently shown panel name ("launcher", "clipboard", ...). Empty only
    // before the first open; close() keeps the last content so reopening is
    // instant and state is preserved.
    property string activeName: ""

    // Esc from a drilled-down panel restores the panel it covered, in place
    // (PopupBase.dismiss pops the stack and hands us the name).
    backAction: function(name) {
        root.swapTo(name, true);
        Panels.current = name;
    }

    // Panel name -> anchor item (bar tray, clock, or null for bar-centered).
    // Set by the Bar; unknown names fall back to bar-centered.
    property var anchorMap: ({})

    // Item currently fading out from a swap, finalized when its fade ends
    // (or instantly if another swap/close lands mid-fade).
    property Item fadingItem: null

    // Panel name -> Loader. Loaders are the lazy boundary: `active` is set
    // once, on first use, and never cleared, so a panel's state survives
    // closing the popup exactly like the old always-instantiated items.
    function loaderFor(name: string): var {
        switch (name) {
        case "media":
            return mediaLoader;
        case "network":
            return networkLoader;
        case "bluetooth":
            return bluetoothLoader;
        case "tray":
            return trayLoader;
        case "calendar":
            return calendarLoader;
        case "launcher":
            return launcherLoader;
        case "wallpapers":
            return wallpaperLoader;
        case "notification":
        case "notifications":
            return notificationLoader;
        case "power":
            return powerLoader;
        case "controlcenter":
            return controlCenterLoader;
        case "nightlight":
            return nightLightLoader;
        case "clipboard":
            return clipboardLoader;
        case "display":
            return displayLoader;
        case "agents":
            return agentsLoader;
        }
        return null;
    }

    // Materialize a panel SYNCHRONOUSLY before anything reads its size or
    // flips its `active`. Loader.active is a direct property set, so the item
    // exists by the time this returns (Loader loads non-async sources in the
    // same call).
    function ensureLoaded(name: string): void {
        const loader = root.loaderFor(name);
        if (!loader)
            return;
        if (!loader.active)
            loader.active = true;
        if (loader.item) {
            loader.item.host = root;
            loader.item.barHeight = root.barHeight;
        }
    }

    readonly property Item currentItem: {
        const loader = root.loaderFor(root.activeName);
        return loader ? loader.item : null;
    }

    contentWidth: root.currentItem ? root.currentItem.contentWidth : 0
    contentHeight: root.currentItem ? root.currentItem.contentHeight : 0

    // Open (or swap to) a panel. x is the window-local center point (-1 =
    // automatic: anchor item center, else bar center). The surface stays
    // pinned bar-centered; only the shell travels. Same name while open just
    // re-seats the shell; toggling closed is togglePanel's job.
    function openPanel(name: string, x: real) {
        // Materialize before anything measures/owns this panel.
        root.ensureLoaded(name);
        root.pendingX = x;
        root.anchorCenterX = -1;
        root.anchorItem = null;
        if (!root.isOpen) {
            root.activeName = name;
            root.syncVisibility();
            // Base open path: map the (fixed) surface, measure, fade in.
            // contentWidth/Height already read the new item, so the first
            // measure lands correctly. Seat AFTER openInternal: the base seats
            // bar-centered inside it, and the host seats per panel.
            root.openInternal();
            glideAnim.stop();
            root.shellShiftX = root.seatFor(name);
        } else if (root.activeName !== name) {
            root.swapTo(name, false);
        } else {
            glideAnim.stop();
            glideAnim.from = root.shellShiftX;
            glideAnim.to = root.seatFor(name);
            glideAnim.restart();
        }
    }

    function togglePanel(name: string) {
        if (root.isOpen && root.activeName === name)
            root.close();
        else
            root.openPanel(name, -1);
    }

    // Show exactly the active content; park everything else invisible at full
    // opacity so the shell fade-in reveals it cleanly. Activation (scans,
    // resets) stays in onIsOpenChanged so it runs post-map, like before.
    function syncVisibility() {
        const items = root.contentItems();
        for (const entry of items) {
            if (!entry.item)
                continue;
            const show = entry.name === root.activeName;
            entry.item.visible = show;
            entry.item.opacity = 1;
        }
        root.finalizeFade();
    }

    function contentItems() {
        return [
            { name: "media", item: mediaLoader.item },
            { name: "network", item: networkLoader.item },
            { name: "bluetooth", item: bluetoothLoader.item },
            { name: "tray", item: trayLoader.item },
            { name: "calendar", item: calendarLoader.item },
            { name: "launcher", item: launcherLoader.item },
            { name: "wallpapers", item: wallpaperLoader.item },
            { name: "notifications", item: notificationLoader.item },
            { name: "power", item: powerLoader.item },
            { name: "controlcenter", item: controlCenterLoader.item },
            { name: "nightlight", item: nightLightLoader.item },
            { name: "clipboard", item: clipboardLoader.item },
            { name: "display", item: displayLoader.item },
            { name: "agents", item: agentsLoader.item }
        ];
    }

    // Window-local seat (panel center) for a panel: anchor item center, an
    // explicit openAt point, else screen center — clamped to the 8px edge rule
    // by the panel's own width. Returned as a shell offset from the surface
    // center (see base seatShiftFor); the surface itself never moves.
    function seatFor(name: string): real {
        const item = root.anchorMap[name] !== undefined ? root.anchorMap[name] : null;
        const shellW = root.currentItem ? root.currentItem.contentWidth : 0;
        return root.seatShiftFor(item, shellW, root.pendingX);
    }

    // Swap to a panel without moving: same content/size/fade swap as below,
    // but the shell stays exactly where it is. Used when navigating from
    // inside the control center — the new panel opens at the control
    // center's seat, not under its own tray icon.
    function openPanelInPlace(name: string) {
        if (!root.isOpen) {
            root.openPanel(name, -1);
            return;
        }
        if (root.activeName !== name) {
            // Drill-down: remember what this panel covers so Esc can return.
            if (root.activeName !== "")
                root.panelBackStack = root.panelBackStack.concat([root.activeName]);
            root.swapTo(name, true);
        }
    }

    // Swap content while open: old fades out (deactivated at once so scans
    // stop), the shell glides to the new seat while easing to the new size,
    // new fades in and takes focus. Position, width and height share the same
    // 260ms OutCubic so they start and end together. The surface and the
    // focus grab are never touched. stay=true skips the glide (in-place).
    function swapTo(name: string, stay: bool) {
        root.finalizeFade();
        // The target panel may never have been opened in this shell; create it
        // before the old content is deactivated so the size/fade math has it.
        root.ensureLoaded(name);
        const old = root.currentItem;
        if (old)
            old.active = false;
        root.activeName = name;
        if (stay) {
            glideAnim.stop();
        } else {
            glideAnim.from = root.shellShiftX;
            glideAnim.to = root.seatFor(name);
            glideAnim.restart();
        }
        const fresh = root.currentItem;
        if (old && fresh && old !== fresh) {
            root.fadingItem = old;
            fadeOut.target = old;
            fadeOut.restart();
        }
        if (fresh) {
            fresh.visible = true;
            fresh.opacity = 0;
            fresh.active = true;
            fadeIn.target = fresh;
            fadeIn.restart();
            Qt.callLater(() => {
                if (root.isOpen && root.currentItem === fresh)
                    fresh.focusFirst();
            });
        }
    }

    function finalizeFade() {
        fadeOut.stop();
        fadeIn.stop();
        if (root.fadingItem) {
            root.fadingItem.visible = false;
            root.fadingItem.opacity = 1;
            root.fadingItem = null;
        }
    }

    onIsOpenChanged: {
        if (root.isOpen) {
            // Tell the other outputs to start dismissing us (niri's
            // DismissCatcher). Set here rather than in openPanel so every open
            // path — IPC toggle, bar item click, control-center tile — is
            // covered.
            Panels.openScreen = root.screen ? String(root.screen.name) : "";
            // Fresh open: the base measured and flipped isOpen; activate the
            // content (resets, scans) and hand it keyboard focus one tick
            // later, once the compositor granted focus to the mapped surface.
            const item = root.currentItem;
            if (item) {
                item.active = true;
                Qt.callLater(() => {
                    if (root.isOpen && root.currentItem === item)
                        item.focusFirst();
                });
            }
        } else {
            // Closed (Esc, grab cleared, toggle, launch/copy from inside):
            // resync Panels.current FIRST. Closes outside the toggle path
            // leave a stale name behind, and the next same-name toggle would
            // only flip it to "" (a silent no-op close) — the user has to
            // press twice. Assigning the same value emits nothing, and the
            // routed closeHost() is a no-op on the already-closed host, so
            // this cannot loop. activeName is kept so reopening the same
            // panel restores its content instantly.
            if (Panels.current !== "")
                Panels.current = "";
            // Release the other outputs' dismiss surfaces. Guarded by name so a
            // second host opening mid-close cannot be cut off by us.
            if (Panels.openScreen === (root.screen ? String(root.screen.name) : ""))
                Panels.openScreen = "";
            root.panelBackStack = [];
            root.finalizeFade();
            if (root.currentItem)
                root.currentItem.active = false;
            root.suspendGrab(false);
        }
    }

    // Loaded panels outlive the Loader's own property bindings, so a bar-height
    // change must be pushed to every already-created one (unloaded panels get
    // the current value in ensureLoaded/onLoaded).
    onBarHeightChanged: {
        for (const entry of root.contentItems()) {
            if (entry.item)
                entry.item.barHeight = root.barHeight;
        }
    }

    NumberAnimation {
        id: fadeOut
        property: "opacity"
        to: 0
        duration: Settings.animationsEnabled ? 150 : 0
        easing.type: Easing.OutCubic
        onFinished: {
            if (root.fadingItem) {
                // `target` may have been retargeted mid-flight; only park the
                // item this run was fading.
                const done = root.fadingItem;
                if (done !== root.currentItem) {
                    done.visible = false;
                    done.opacity = 1;
                }
                root.fadingItem = null;
            }
        }
    }

    NumberAnimation {
        id: fadeIn
        property: "opacity"
        to: 1
        duration: Settings.animationsEnabled ? 180 : 0
        easing.type: Easing.OutCubic
    }

    // Shell travel between seats. Retargeting mid-flight restarts from the
    // current rendered offset, so rapid swaps stay seamless.
    NumberAnimation {
        id: glideAnim
        target: root
        property: "shellShiftX"
        duration: Settings.animationsEnabled ? 260 : 0
        easing.type: Easing.OutCubic
    }

    // Lazy panel boundary. `source` (not an inline component) keeps the file
    // out of the boot-time QML compilation: only the panel the user opens is
    // compiled, and once active it stays alive so state survives a close.
    Loader {
        id: mediaLoader
        anchors.fill: parent
        active: false
        source: "MediaPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: networkLoader
        anchors.fill: parent
        active: false
        source: "NetworkPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: bluetoothLoader
        anchors.fill: parent
        active: false
        source: "BluetoothPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: trayLoader
        anchors.fill: parent
        active: false
        source: "TrayPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: calendarLoader
        anchors.fill: parent
        active: false
        source: "CalendarPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: launcherLoader
        anchors.fill: parent
        active: false
        source: "LauncherPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: wallpaperLoader
        anchors.fill: parent
        active: false
        source: "WallpaperPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: notificationLoader
        anchors.fill: parent
        active: false
        source: "NotificationPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: powerLoader
        anchors.fill: parent
        active: false
        source: "PowerPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: controlCenterLoader
        anchors.fill: parent
        active: false
        source: "ControlCenterPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: nightLightLoader
        anchors.fill: parent
        active: false
        source: "NightLightPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: clipboardLoader
        anchors.fill: parent
        active: false
        source: "ClipboardPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: displayLoader
        anchors.fill: parent
        active: false
        source: "DisplayPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }

    Loader {
        id: agentsLoader
        anchors.fill: parent
        active: false
        source: "AgentsPanel.qml"
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = false;
        }
    }
}
