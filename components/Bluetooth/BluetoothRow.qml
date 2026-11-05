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
    readonly property bool pairing: !!device && device.pairing
    // Pairing keeps state Disconnected, so it must be part of busy —
    // otherwise the button still says "pair" mid-pairing and pressing it
    // routes to activate() -> cancelPair(), killing the attempt just started.
    readonly property bool busy: connecting || disconnecting || pairing
    readonly property bool paired: !!device && (device.paired || device.bonded)
    readonly property bool blocked: !!device && device.blocked
    readonly property string displayName: device
        ? (device.name || device.deviceName || "unknown") : ""

    // Row icon follows the device state: pairing/connecting -> active,
    // connected -> on, available -> simple generic mark.
    readonly property string icon: {
        if (root.busy || (root.device && root.device.pairing))
            return BluetoothStatus.iconDir + "/bluetooth-active.svg";
        if (root.connected)
            return BluetoothStatus.iconDir + "/bluetooth-on.svg";
        return BluetoothStatus.iconDir + "/bluetooth.svg";
    }

    // Action button mode: pair/connect/cancel/disconnect.
    readonly property string action: {
        if (connecting || pairing)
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
    radius: Radii.pill(height)
    // Hover state layer stays on while the pointer is over one of the action
    // controls too (they take hover delivery, so rowHover.containsMouse drops to
    // false). Connected rows are permanently primary and ignore it.
    color: root.connected ? Colors.primary
        : (rowHover.containsMouse || actionButton.hovered || busySpinner.hovered
            || forgetButton.hovered || editButton.hovered)
            ? Settings.innerSurface(Colors.surface_container_high)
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

        TintedIcon {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(root.barHeight * 0.44 * Settings.iconScale)
            height: width
            path: root.icon
            tint: root.connected ? Colors.on_primary : Colors.on_surface_variant
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x - actions.width - 8
            spacing: 1

            Text {
                width: parent.width
                text: root.displayName
                color: root.connected ? Colors.on_primary : Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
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
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
            }
        }

        Row {
            id: actions
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            ActionButton {
                id: actionButton
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                accent: root.connected
                // No dead "pair" button: activate() no-ops pairing on blocked
                // devices (mirrors DankMaterialShell's "Cannot pair" state).
                visible: !root.busy && !(root.action === "pair" && root.blocked)
                label: root.actionLabel
                onActivated: {
                    if (root.action === "disconnect")
                        root.disconnectRequested();
                    else
                        root.connectRequested();
                }
            }

            Spinner {
                id: busySpinner
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                visible: root.busy
                tint: Colors.tertiary
                interactive: true
                onActivated: root.cancelRequested()
            }

            IconButton {
                id: forgetButton
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                glyph: "\u{f01b4}"
                // Connected rows are `primary`; the muted/error tints vanish
                // there, so use on_primary + a translucent state layer.
                tint: root.connected ? Colors.on_primary : Colors.error
                hoverColor: root.connected
                    ? Qt.rgba(Colors.on_primary.r, Colors.on_primary.g, Colors.on_primary.b, 0.12)
                    : Settings.innerSurface(Colors.surface_container_highest)
                visible: root.paired
                onActivated: root.forgetRequested()
            }

            IconButton {
                id: editButton
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                glyph: "\u{f013}"
                tint: root.connected ? Colors.on_primary : Colors.on_surface_variant
                hoverColor: root.connected
                    ? Qt.rgba(Colors.on_primary.r, Colors.on_primary.g, Colors.on_primary.b, 0.12)
                    : Settings.innerSurface(Colors.surface_container_highest)
                onActivated: root.editRequested()
            }
        }
    }
}
