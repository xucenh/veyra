import QtQuick
import Quickshell

// Shared popup surface: ONE layer-shell window per bar hosting every
// user-toggled panel. Opening a panel while another is open swaps the content
// inside the same surface — no destroy/recreate, no focus-grab fight — with
// the shell easing to the new width/height and a content crossfade.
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

    // Widest content wins (wallpaper carousel ~800). The surface keeps this
    // width for the whole open and never resizes mid-open (a layer-shell
    // reconfigure flashes); narrower shells sit centered, and `mask` clips
    // input to the shell so the rest is click-through.
    readonly property real hostMaxWidth: 800
    implicitWidth: root.hostMaxWidth + root.elevationMargin * 2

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
        default:
            return null;
        }
    }

    contentWidth: root.currentItem ? root.currentItem.contentWidth : 0
    contentHeight: root.currentItem ? root.currentItem.contentHeight : 0

    // Open (or swap to) a panel. x is the window-local center point (-1 =
    // automatic: anchor item center, else bar center). Same name while open
    // only re-seats the anchor; toggling closed is togglePanel's job.
    function openPanel(name: string, x: real) {
        root.anchorCenterX = x;
        const next = root.anchorMap[name] !== undefined ? root.anchorMap[name] : null;
        root.anchorItem = next;
        if (!root.isOpen) {
            root.activeName = name;
            root.syncVisibility();
            // Base open path: size the (fixed) surface, map, measure, fade in.
            // contentWidth/Height already read the new item, so the first
            // measure lands correctly.
            root.openInternal();
        } else if (root.activeName !== name) {
            root.swapTo(name);
        } else {
            root.updateAnchorRect();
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
            { name: "clipboard", item: clipboardContent }
        ];
    }

    // Swap content while open: old fades out (deactivated at once so scans
    // stop), shell eases to the new size, new fades in and takes focus.
    // The surface and the focus grab are never touched.
    function swapTo(name: string) {
        root.finalizeFade();
        const old = root.currentItem;
        if (old)
            old.active = false;
        root.activeName = name;
        root.updateAnchorRect();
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
            // Closed (Esc, grab cleared, toggle): stop scans/watches at once,
            // park any mid-swap fade. activeName is kept so reopening the
            // same panel restores its content instantly.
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
        duration: 150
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
        duration: 180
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
}
