import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services
import qs.components.Popups

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    // Floating island (inset margins) vs sticky full-width bar. Owned by
    // Settings (persisted, toggled from the settings window).
    anchors {
        top: true
        left: true
        right: true
    }
    margins {
        top: Settings.barFloating ? 3 : 0
        left: Settings.barFloating ? 100 : 0
        right: Settings.barFloating ? 100 : 0
    }

    implicitHeight: Settings.barHeight
    // Always transparent: the BarPopup below draws the pill. The panel only
    // reserves input space (exclusiveZone) and parents every popup.
    color: "transparent"
    // Render above normal windows (default Top layer); tiled windows still
    // avoid the bar via exclusiveZone.
    aboveWindows: true
    // Layer-shell exclusion only extends from the screen edge, so a floating
    // bar still reserves its full height + top gap; side margins stay visual.
    exclusiveZone: implicitHeight

    readonly property var hyprMonitor: screen ? Hyprland.monitorFor(screen) : null

    // The bar surface: unique raw PopupWindow (NOT PopupBase) covering this
    // panel exactly. It draws the pill and hosts all bar content; the panel
    // above stays transparent and remains the parent of every popup.
    BarPopup {
        id: barPopup
        anchorWindow: bar
        barHeight: bar.height

        Row {
            id: leftZone
            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Workspaces {
                id: workspaces
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
                monitor: bar.hyprMonitor
            }

            MediaTray {
                id: mediaTray
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
                open: popupHost.isOpen && popupHost.activeName === "media"
                onClicked: popupHost.togglePanel("media")
            }
        }

        Row {
            id: centerZone
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Clock {
                id: clock
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
                onClicked: popupHost.togglePanel("calendar")
            }

            NotificationIcon {
                id: notificationIcon
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
                open: popupHost.isOpen && popupHost.activeName === "notifications"
                onClicked: popupHost.togglePanel("notifications")
            }
        }

        Row {
            id: rightZone
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            layoutDirection: Qt.RightToLeft
            spacing: 1

            Battery {
                id: battery
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
                open: popupHost.isOpen && popupHost.activeName === "power"
                onClicked: popupHost.togglePanel("power")
            }

            NetworkTray {
                id: networkTray
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
                onClicked: popupHost.togglePanel("network")
            }

            BluetoothTray {
                id: bluetoothTray
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
                onClicked: popupHost.togglePanel("bluetooth")
            }

            KeyboardTray {
                id: keyboardTray
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
            }

            TrayIcon {
                id: trayIcon
                anchors.verticalCenter: parent.verticalCenter
                barHeight: bar.height
                open: popupHost.isOpen && popupHost.activeName === "tray"
                onClicked: popupHost.togglePanel("tray")
            }
        }
    }

    // Single shared popup surface for every user-toggled panel. Content and
    // anchors swap inside it (see PopupHost); OSD and Polkit keep their own
    // surfaces (different lifecycles).
    PopupHost {
        id: popupHost
        anchorWindow: bar
        // Bar content lives in BarPopup's pill (exact panel cover), so seat
        // math maps against its contentBase; the panel stays the popup parent.
        anchorContentItem: barPopup.contentBase
        barHeight: bar.height
        anchorMap: {
            "media": mediaTray,
            "network": networkTray,
            "bluetooth": bluetoothTray,
            "tray": trayIcon,
            "calendar": clock,
            "launcher": clock,
            "wallpapers": clock,
            "notifications": notificationIcon,
            "power": battery,
            "controlcenter": null,
            "nightlight": clock,
            "clipboard": clock
        }
    }

    OsdPopup {
        id: osdPopup
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        anchorItem: clock
        barHeight: bar.height
    }

    // PolicyKit prompt, top-center like the launcher (anchorItem: null).
    // Daemon-driven: shell.qml opens/closes this on the focused bar.
    PolkitPanel {
        id: polkitPanel
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        anchorItem: null
        barHeight: bar.height
    }

    // Show the OSD on the monitor that owns the focused workspace only, so a
    // volume/brightness change does not light up every bar at once.
    Connections {
        target: Osd
        enabled: bar.hyprMonitor !== null && Hyprland.focusedMonitor !== null && Hyprland.focusedMonitor.name === bar.hyprMonitor.name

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
