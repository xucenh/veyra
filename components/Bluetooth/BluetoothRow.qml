import QtQuick
import Quickshell.Bluetooth
import qs.services
import qs.components.Networking
import qs.components.Bluetooth

Rectangle {
    id: root

    required property var device
    required property int barHeight

    signal connectRequested
    signal disconnectRequested
    signal forgetRequested
    signal cancelRequested
    signal editRequested

    readonly property int state: device ? device.state : BluetoothDeviceState.Disconnected
    readonly property bool connecting: state === BluetoothDeviceState.Connecting
    readonly property bool disconnecting: state === BluetoothDeviceState.Disconnecting
    readonly property bool connected: state === BluetoothDeviceState.Connected
    readonly property bool busy: connecting || disconnecting
    readonly property bool paired: !!device && (device.paired || device.bonded)
    readonly property string displayName: device
        ? (device.name || device.deviceName || "unknown") : ""

    // Action button mode: paire?/connect/cancel/disconnect.
    readonly property string action: {
        if (connecting)
            return "cancel";
        if (connected)
            return "disconnect";
        if (paired)
            return "connect";
        return "pair";
    }
    readonly property string actionLabel: {
        switch (action) {
        case "cancel":     return "cancel";
        case "disconnect": return "disconnect";
        case "connect":    return "connect";
        default:           return "pair";
        }
    }

    implicitHeight: Math.round(barHeight * 1.05)
    radius: height / 2
    color: connected ? Colors.primary
        : rowHover.containsMouse ? Colors.surface_container_high
        : "transparent"

    // Declared before `content` so it sits underneath; the action buttons in
    // `content` stay clickable. A MouseArea declared after would cover them.
    MouseArea {
        id: rowHover
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: (mouse) => {
            if (mouse.button === Qt.RightButton) {
                root.editRequested();
                return;
            }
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
            color: root.connected ? Colors.on_primary : Colors.on_surface_variant
            font.family: "IosevkaTerm Nerd Font"
            font.pixelSize: Math.round(root.barHeight * 0.44)
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x - actions.width - 8
            spacing: 1

            Text {
                width: parent.width
                text: root.displayName
                color: root.connected ? Colors.on_primary : Colors.on_surface
                font.pixelSize: Math.round(root.barHeight * 0.4)
                font.bold: root.connected
                elide: Text.ElideRight
            }

            Text {
                text: root.device && root.device.batteryAvailable
                    ? BluetoothStatus.statusFor(root.device) + "  " + Math.round(root.device.battery * 100) + "%"
                    : BluetoothStatus.statusFor(root.device)
                color: root.busy ? Colors.tertiary
                    : root.connected ? Colors.on_primary
                    : Colors.on_surface_variant
                font.pixelSize: Math.round(root.barHeight * 0.32)
            }
        }

        Row {
            id: actions
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            ActionButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                accent: root.connected
                visible: !root.busy
                label: root.actionLabel
                onActivated: {
                    if (root.action === "disconnect")
                        root.disconnectRequested();
                    else
                        root.connectRequested();
                }
            }

            Spinner {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                visible: root.busy
                tint: Colors.tertiary
                interactive: true
                onActivated: root.cancelRequested()
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                glyph: "\u{f01b4}"
                tint: Colors.error
                visible: root.paired
                onActivated: root.forgetRequested()
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                glyph: "\u{f013}"
                onActivated: root.editRequested()
            }
        }
    }
}
