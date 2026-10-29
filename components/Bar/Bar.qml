import QtQuick
import Quickshell
import qs.services
import qs.components.Popups

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    // The bar's layer surface is ALWAYS full-width and flush to the top edge:
    // floating is drawn INSIDE it by BarPopup (inset pill). Margins are
    // deliberately NOT used — a margin change on an already-mapped surface is
    // not reliably re-applied (the surface keeps the margins of its first
    // frame), so a restart with `barFloating: false` in settings.json left the
    // bar inset but with square corners. It also keeps the surface from ever
    // being reconfigured on a toggle (the Qt 6.12 screen-change crash class).
    anchors {
        top: true
        left: true
        right: true
    }

    // Fixed once, never resized: barMax + the floating top inset + the shadow
    // frame below the pill. The pill eases inside it (see BarPopup), so
    // floating/sticky and bar-height changes never reconfigure the layer
    // surface. Keep the 40 in sync with BarPopup.elevationMargin.
    implicitHeight: Settings.barMax + Settings.barTopGap + 40
    // The pill itself draws the bar (BarPopup below). The surface stays
    // transparent; `mask` keeps everything outside the pill click-through.
    color: "transparent"
    // Render above normal windows (default Top layer) but below fullscreen
    // ones — the bar hides under fullscreen by design. Top layer surfaces are
    // still drawn at full scale by the scroll overview (it skips xdg-popups,
    // which is why the pill lives here and not in a PopupWindow), so the bar
    // stays visible there too.
    aboveWindows: true
    // Reserve exactly the visible bar height: the surface is taller (shadow
    // frame), so implicitHeight would over-reserve. A floating pill's top gap
    // stays inside the same reservation.
    exclusiveZone: Settings.barHeight

    // Limit input to the pill so the transparent shadow frame is
    // click-through.
    mask: Region {
        item: barPopup.contentBase
    }

    // Output name of this bar's screen (Hyprland monitor name / niri output),
    // resolved through the session backend so no compositor module is imported
    // here. Used to keep the OSD (and other focus-following UI) on the focused
    // output's bar only.
    readonly property string monitorName: Session.ops ? Session.ops.outputNameFor(screen) : ""

    // Horizontal inset of the first bar item, chosen to equal the vertical gap
    // WorkspaceStrip leaves around its pills ((barHeight - normalSize)/2, with
    // normalSize = round(barHeight * 0.56)): the focus pill then sits the same
    // distance from the bar's left edge as from its top/bottom, at every bar
    // height (a fixed 8 px only matched at the default 36).
    readonly property int contentInset: {
        const h = Settings.barHeight;
        return Math.round((h - Math.round(h * 0.56)) / 2);
    }

    // The bar pill, drawn directly in this panel surface (NOT a PopupWindow:
    // the overview skips xdg-popups, so a popup pill vanished there). Hosts
    // all bar content; its geometry is panel-local, which is what PopupBase
    // seat math maps against via `contentBase`.
    BarPopup {
        id: barPopup
        anchors.fill: parent
        barHeight: Settings.barHeight
        panelWidth: bar.width

        Row {
            id: leftZone
            anchors.left: parent.left
            anchors.leftMargin: bar.contentInset
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Workspaces {
                id: workspaces
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                screen: bar.screen
            }

            MediaTray {
                id: mediaTray
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                open: popupHost.isOpen && popupHost.activeName === "media"
                onClicked: popupHost.togglePanel("media")
            }
        }

        Row {
            id: centerZone
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Taskbar {
                id: taskbar
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                screen: bar.screen
                // niri: niri reports no focused window while a popup owns the
                // keyboard, so the focus circle would vanish under an open
                // panel. Hold it on the last focused window while any of the
                // shell's popups is up (shared host, polkit prompt, this
                // taskbar's own menu). All of them take exclusive keyboard
                // focus on niri. Only THIS bar holds when its monitor is the
                // focused one — otherwise every bar would resurrect its own
                // stale focus window while a panel was open somewhere else.
                // Hyprland keeps its active window through the grab, so the
                // hold stays off there.
                holdActive: Session.isNiri && bar.monitorName !== "" && Session.focusedOutputName === bar.monitorName && (Panels.anyOpen || Polkit.active || taskbar.menuKey !== "")
            }
        }

        Row {
            id: rightZone
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            layoutDirection: Qt.RightToLeft
            spacing: 1

            Clock {
                id: clock
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                onClicked: popupHost.togglePanel("calendar")
            }

            Battery {
                id: battery
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                open: popupHost.isOpen && popupHost.activeName === "power"
                onClicked: popupHost.togglePanel("power")
            }

            NetworkTray {
                id: networkTray
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                onClicked: popupHost.togglePanel("network")
            }

            BluetoothTray {
                id: bluetoothTray
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                onClicked: popupHost.togglePanel("bluetooth")
            }

            NotificationIcon {
                id: notificationIcon
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                open: popupHost.isOpen && popupHost.activeName === "notifications"
                onClicked: popupHost.togglePanel("notifications")
            }

            KeyboardTray {
                id: keyboardTray
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
            }

            TrayIcon {
                id: trayIcon
                anchors.verticalCenter: parent.verticalCenter
                barHeight: Settings.barHeight
                open: popupHost.isOpen && popupHost.activeName === "tray"
                onClicked: popupHost.togglePanel("tray")
            }
        }
    }

    // Single shared popup surface for every user-toggled panel. Content and
    // anchors swap inside it (see PopupHost); OSD and Polkit keep their own
    // surfaces (different lifecycles). All three are PopupBase PanelWindows on
    // WlrLayer.Overlay (own layer, never the bar's), so they draw above
    // fullscreen windows and stay visible in the scroll overview; the bar
    // itself is only a geometry reference for their seat math.
    PopupHost {
        id: popupHost
        anchorWindow: bar
        // Bar content lives in the pill, so seat math maps against its
        // contentBase; the panel stays the geometry reference.
        anchorContentItem: barPopup.contentBase
        barHeight: Settings.barHeight
        anchorMap: {
            "media": mediaTray,
            "network": networkTray,
            "bluetooth": bluetoothTray,
            "tray": trayIcon,
            "calendar": clock,
            "launcher": null,
            "wallpapers": null,
            "notifications": notificationIcon,
            "power": battery,
            "controlcenter": null,
            "nightlight": clock,
            "clipboard": null,
            "display": null
        }
    }

    OsdPopup {
        id: osdPopup
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        anchorItem: null
        barHeight: Settings.barHeight
    }

    // Taskbar tooltip + menu on one PopupBase surface. Bar syncs it off
    // Taskbar.menuKey/hoverKey (menu wins): a key morphs the open
    // surface in place (PopupHost-style swap), nulls close it. Closing from
    // inside (grab-clear, Esc, row click) clears menuAddr only once fully
    // hidden — the tip's snapshot outlives the fade, so close always
    // animates whole content. hoverAddr clears on mouse-leave alone, so a
    // menu close while still hovering morphs back into the tooltip.
    TaskbarTip {
        id: taskbarTip
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        barHeight: Settings.barHeight
        taskbar: taskbar
        onCloseSettled: {
            if (taskbar.menuKey !== "")
                taskbar.menuKey = "";
        }
    }

    Connections {
        target: taskbar
        function onMenuKeyChanged() {
            taskbarTip.sync();
        }
        function onHoverKeyChanged() {
            taskbarTip.sync();
        }
    }

    // PolicyKit prompt, top-center like the launcher (anchorItem: null).
    // Daemon-driven: shell.qml opens/closes this on the focused bar.
    PolkitPanel {
        id: polkitPanel
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        anchorItem: null
        barHeight: Settings.barHeight
    }

    // Show the OSD on the monitor that owns the focused workspace only, so a
    // volume/brightness change does not light up every bar at once.
    Connections {
        target: Osd
        enabled: bar.monitorName !== "" && Session.focusedOutputName === bar.monitorName

        function onShown() {
            osdPopup.open();
        }

        function onHidden() {
            osdPopup.close();
        }
    }

    // Host state for shell.qml's routing (ids are file-private, so the raw
    // popupHost id cannot be read from outside the Bar).
    readonly property bool hostOpen: popupHost.isOpen
    readonly property string hostPanel: popupHost.activeName

    // Entry points for shell.qml's Panels.current routing: open (or swap to)
    // a panel on this bar, or close the host.
    function openHostPanel(name: string, x: real) {
        popupHost.openPanel(name, x);
    }

    function closeHost() {
        popupHost.close();
    }

    function showPolkit() {
        if (!polkitPanel.isOpen)
            polkitPanel.open();
    }

    function hidePolkit() {
        if (polkitPanel.isOpen)
            polkitPanel.close();
    }
}
