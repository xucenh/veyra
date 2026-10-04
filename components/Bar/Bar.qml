import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services
import qs.components.Popups

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    anchors {
        top: true
        left: true
        right: true
    }

    implicitHeight: 36
    color: Colors.background
    exclusiveZone: implicitHeight

    readonly property var hyprMonitor: screen ? Hyprland.monitorFor(screen) : null

    Rectangle {
        id: background
        anchors.fill: parent
        color: Colors.surface

        // Right-click on empty bar space opens the control center. Declared
        // before the bar items so their own MouseAreas sit on top and win.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onClicked: controlCenterPanel.toggle()
        }
    }

    Workspaces {
        id: workspaces
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        barHeight: bar.height
        monitor: bar.hyprMonitor
    }

    Clock {
        id: clock
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        barHeight: bar.height
        onClicked: calendarPanel.toggle()
    }

    NotificationIcon {
        id: notificationIcon
        anchors.left: clock.right
        anchors.leftMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        barHeight: bar.height
        open: notificationPanel.isOpen
        onClicked: notificationPanel.toggle()
    }

    NetworkTray {
        id: networkTray
        anchors.right: battery.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        barHeight: bar.height
        onClicked: networkPanel.toggle()
    }

    BluetoothTray {
        id: bluetoothTray
        anchors.right: networkTray.left
        anchors.rightMargin: 2
        anchors.verticalCenter: parent.verticalCenter
        barHeight: bar.height
        onClicked: bluetoothPanel.toggle()
    }

    TrayIcon {
        id: trayIcon
        anchors.right: bluetoothTray.left
        anchors.rightMargin: 2
        anchors.verticalCenter: parent.verticalCenter
        barHeight: bar.height
        open: trayPanel.isOpen
        onClicked: trayPanel.toggle()
    }

    Battery {
        id: battery
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        barHeight: bar.height
        open: powerPanel.isOpen
        onClicked: powerPanel.toggle()
    }

    NetworkPanel {
        id: networkPanel
        anchorWindow: bar
        anchorItem: networkTray
        barHeight: bar.height
    }

    BluetoothPanel {
        id: bluetoothPanel
        anchorWindow: bar
        anchorItem: bluetoothTray
        barHeight: bar.height
    }

    TrayPanel {
        id: trayPanel
        anchorWindow: bar
        anchorItem: trayIcon
        barHeight: bar.height
    }

    CalendarPanel {
        id: calendarPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    LauncherPanel {
        id: launcherPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    WallpaperPanel {
        id: wallpaperPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    NotificationPanel {
        id: notificationPanel
        anchorWindow: bar
        anchorItem: notificationIcon
        barHeight: bar.height
    }

    OsdPopup {
        id: osdPopup
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    PowerPanel {
        id: powerPanel
        anchorWindow: bar
        anchorItem: battery
        barHeight: bar.height
    }

    NightLightPanel {
        id: nightLightPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    ControlCenterPanel {
        id: controlCenterPanel
        anchorWindow: bar
        anchorItem: null
        barHeight: bar.height

        // Open the requested panel on this same bar, under its tray item.
        onPanelRequested: name => {
            if (name === "network")
                networkPanel.toggle();
            else if (name === "bluetooth")
                bluetoothPanel.toggle();
            else if (name === "power")
                powerPanel.toggle();
            else if (name === "nightlight")
                nightLightPanel.toggle();
        }
    }

    // Show the OSD on the monitor that owns the focused workspace only, so a
    // volume/brightness change does not light up every bar at once.
    Connections {
        target: Osd
        enabled: bar.hyprMonitor !== null
            && Hyprland.focusedMonitor !== null
            && Hyprland.focusedMonitor.name === bar.hyprMonitor.name

        function onShown() {
            osdPopup.open();
        }

        function onHidden() {
            osdPopup.close();
        }
    }

    function toggleWallpaperPanel() {
        wallpaperPanel.toggle();
    }

    function toggleLauncherPanel() {
        launcherPanel.toggle();
    }

    function toggleBluetoothPanel() {
        bluetoothPanel.toggle();
    }

    function togglePowerPanel() {
        powerPanel.toggle();
    }

    function toggleControlCenterPanel() {
        controlCenterPanel.toggle();
    }

    function toggleNightLightPanel() {
        nightLightPanel.toggle();
    }
}
