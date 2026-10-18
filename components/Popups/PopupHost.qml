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
// truth; shell.qml routes it to the focused bar's host. Content items are all
// instantiated once and kept alive, so swap-back keeps search text, scroll
// position and mode. Each content exposes:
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

    // Panel name -> anchor item (bar tray, clock, or null for bar-centered).
    // Set by the Bar; unknown names fall back to bar-centered.
    property var anchorMap: ({})

    // Item currently fading out from a swap, finalized when its fade ends
    // (or instantly if another swap/close lands mid-fade).
    property Item fadingItem: null

    readonly property Item currentItem: {
        switch (root.activeName) {
        case "media":
            return mediaContent;
        case "network":
            return networkContent;
        case "bluetooth":
            return bluetoothContent;
        case "tray":
            return trayContent;
        case "calendar":
            return calendarContent;
        case "launcher":
            return launcherContent;
        case "wallpapers":
            return wallpaperContent;
        case "notification":
        case "notifications":
            return notificationContent;
        case "power":
            return powerContent;
        case "controlcenter":
            return controlCenterContent;
        case "nightlight":
            return nightLightContent;
        case "clipboard":
            return clipboardContent;
        case "display":
            return displayContent;
        default:
            return null;
        }
    }

    contentWidth: root.currentItem ? root.currentItem.contentWidth : 0
    contentHeight: root.currentItem ? root.currentItem.contentHeight : 0

    // Open (or swap to) a panel. x is the window-local center point (-1 =
    // automatic: anchor item center, else bar center). The surface stays
    // pinned bar-centered; only the shell travels. Same name while open just
    // re-seats the shell; toggling closed is togglePanel's job.
    function openPanel(name: string, x: real) {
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
            const show = entry.name === root.activeName;
            entry.item.visible = show;
            entry.item.opacity = 1;
        }
        root.finalizeFade();
    }

    function contentItems() {
        return [
            { name: "media", item: mediaContent },
            { name: "network", item: networkContent },
            { name: "bluetooth", item: bluetoothContent },
            { name: "tray", item: trayContent },
            { name: "calendar", item: calendarContent },
            { name: "launcher", item: launcherContent },
            { name: "wallpapers", item: wallpaperContent },
            { name: "notifications", item: notificationContent },
            { name: "power", item: powerContent },
            { name: "controlcenter", item: controlCenterContent },
            { name: "nightlight", item: nightLightContent },
            { name: "clipboard", item: clipboardContent },
            { name: "display", item: displayContent }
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
        if (root.activeName !== name)
            root.swapTo(name, true);
    }

    // Swap content while open: old fades out (deactivated at once so scans
    // stop), the shell glides to the new seat while easing to the new size,
    // new fades in and takes focus. Position, width and height share the same
    // 260ms OutCubic so they start and end together. The surface and the
    // focus grab are never touched. stay=true skips the glide (in-place).
    function swapTo(name: string, stay: bool) {
        root.finalizeFade();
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
            root.finalizeFade();
            if (root.currentItem)
                root.currentItem.active = false;
            root.suspendGrab(false);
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

    MediaPanel {
        id: mediaContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    NetworkPanel {
        id: networkContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    BluetoothPanel {
        id: bluetoothContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    TrayPanel {
        id: trayContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    CalendarPanel {
        id: calendarContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    LauncherPanel {
        id: launcherContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    WallpaperPanel {
        id: wallpaperContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    NotificationPanel {
        id: notificationContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    PowerPanel {
        id: powerContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    ControlCenterPanel {
        id: controlCenterContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    NightLightPanel {
        id: nightLightContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    ClipboardPanel {
        id: clipboardContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }

    DisplayPanel {
        id: displayContent
        anchors.fill: parent
        visible: false
        host: root
        barHeight: root.barHeight
    }
}
