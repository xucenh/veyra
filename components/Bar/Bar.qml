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

    function toggleWallpaperPanel() {
        wallpaperPanel.toggle();
    }

    function toggleLauncherPanel() {
        launcherPanel.toggle();
    }
}
