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
    color: Colors.surface_container
    exclusiveZone: implicitHeight

    readonly property var hyprMonitor: screen ? Hyprland.monitorFor(screen) : null

    Rectangle {
        id: background
        anchors.fill: parent
        color: Colors.surface_container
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

    Rectangle {
        id: menuButton
        anchors.right: trayIcon.left
        anchors.rightMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: menuText.implicitWidth + 12
        height: Math.round(bar.height * 0.62)
        radius: height / 2
        color: menuArea.containsMouse ? Colors.surface_container_high : "transparent"

        Text {
            id: menuText
            anchors.centerIn: parent
            text: "\u{f035c}"
            color: Colors.on_surface
            font.family: "IosevkaTerm Nerd Font"
            font.pixelSize: Math.round(bar.height * 0.45)
        }

        MouseArea {
            id: menuArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: examplePopup.toggle()
        }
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

    ExamplePopup {
        id: examplePopup
        anchorWindow: bar
        anchorItem: menuButton
    }
}
