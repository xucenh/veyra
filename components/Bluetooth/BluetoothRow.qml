import QtQuick
import Quickshell.Bluetooth
import qs.services
import qs.components.Networking

Rectangle {
    id: root

    required property var device
    required property int barHeight

    signal connectRequested
    signal disconnectRequested
    signal forgetRequested

    readonly property bool connected: !!device && device.connected
    readonly property bool busy: !!device && (device.state === BluetoothDeviceState.Connecting
        || device.state === BluetoothDeviceState.Disconnecting)
    readonly property bool paired: !!device && (device.paired || device.bonded)

    implicitHeight: Math.round(barHeight * 1.05)
    radius: 10
    color: connected ? Colors.primary_container
        : rowHover.containsMouse ? Colors.surface_container_high
        : "transparent"

    // Declared before `content` so it sits underneath; the action buttons in
    // `content` stay clickable. A MouseArea declared after would cover them.
    MouseArea {
        id: rowHover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (root.busy)
                return;
            if (root.connected)
                root.disconnectRequested();
            else
                root.connectRequested();
        }
    }

    Row {
        id: content
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 6
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: BluetoothStatus.iconFor(root.device)
            color: root.connected ? Colors.on_primary_container : Colors.on_surface_variant
            font.family: "IosevkaTerm Nerd Font"
            font.pixelSize: Math.round(root.barHeight * 0.44)
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x - actions.width - 8
            spacing: 1

            Text {
                width: parent.width
                text: root.device ? (root.device.name || root.device.deviceName || "unknown") : ""
                color: root.connected ? Colors.on_primary_container : Colors.on_surface
                font.pixelSize: Math.round(root.barHeight * 0.4)
                font.bold: root.connected
                elide: Text.ElideRight
            }

            Text {
                text: root.device && root.device.batteryAvailable
                    ? BluetoothStatus.statusFor(root.device) + "  " + Math.round(root.device.battery * 100) + "%"
                    : BluetoothStatus.statusFor(root.device)
                color: root.busy ? Colors.tertiary
                    : root.connected ? Colors.primary
                    : Colors.on_surface_variant
                font.pixelSize: Math.round(root.barHeight * 0.32)
            }
        }

        Row {
            id: actions
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            IconButton {
                barHeight: root.barHeight
                glyph: "\u{f01b4}"
                tint: Colors.error
                visible: root.paired
                onActivated: root.forgetRequested()
            }
        }
    }
}
