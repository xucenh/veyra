import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services
import qs.components.Popups

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    // true = floating island (inset margins, no reserved space);
    // false = stuck to the top edge (current behavior).
    property bool floating: true

    anchors {
        top: true
        left: true
        right: true
    }
    margins {
        top: floating ? 3 : 0
        left: floating ? 100 : 0
        right: floating ? 100 : 0
    }

    implicitHeight: Settings.barHeight
    color: floating ? "transparent" : Colors.background
    // Render above normal windows (default Top layer); tiled windows still
    // avoid the bar via exclusiveZone.
    aboveWindows: true
    // Layer-shell exclusion only extends from the screen edge, so a floating
    // bar still reserves its full height + top gap; side margins stay visual.
    exclusiveZone: implicitHeight

    readonly property var hyprMonitor: screen ? Hyprland.monitorFor(screen) : null

    Rectangle {
        id: background
        anchors.fill: parent
        color: Colors.surface
        radius: floating ? height / 2 : 0

        // Right-click on empty bar space opens the control center under the
        // cursor. The click x is window-local (background fills the window),
        // matching PopupBase.openAt(x); IPC toggles still land bar-centered.
        // Declared before the bar items so their MouseAreas sit on top & win.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onClicked: mouse => {
                if (Panels.current === "controlcenter")
                    Panels.toggle("controlcenter");
                else
                    Panels.toggleAt("controlcenter", mouse.x);
            }
        }
    }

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

    // Single shared popup surface for every user-toggled panel. Content and
    // anchors swap inside it (see PopupHost); OSD and Polkit keep their own
    // surfaces (different lifecycles).
    PopupHost {
        id: popupHost
        anchorWindow: bar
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
        anchorItem: clock
        barHeight: bar.height
    }

    // PolicyKit prompt, top-center like the launcher (anchorItem: null).
    // Daemon-driven: shell.qml opens/closes this on the focused bar.
    PolkitPanel {
        id: polkitPanel
        anchorWindow: bar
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
