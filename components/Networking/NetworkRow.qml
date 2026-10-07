import QtQuick
import Quickshell.Networking
import qs.services

Rectangle {
    id: root

    required property var network
    required property int barHeight
    // True for remembered (last-seen) entries: plain snapshot data, no live
    // object, so no edit/forget/reconnect actions — tap re-scans instead.
    property bool stale: false

    signal connectRequested
    signal reconnectRequested
    signal editRequested
    signal forgetRequested

    readonly property bool connected: !!network && network.connected
    readonly property bool known: !!network && network.known
    readonly property bool busy: !!network && network.stateChanging
    readonly property bool secure: !!network && network.security !== WifiSecurityType.Open
    readonly property real strength: network ? network.signalStrength : 0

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
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (!root.connected && !root.busy)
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
            // Secure badge only for unconnected password networks (PSK
            // prompt); connected rows show plain or nonet variant.
            path: NetStatus.wifiIcon(
                root.strength,
                root.secure && !root.connected && !root.known,
                root.connected && NetStatus.noInternet)
            tint: root.connected ? Colors.on_primary : Colors.on_surface_variant
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x - actions.width - 8
            spacing: 1

            Text {
                width: parent.width
                text: root.network ? (root.network.name || "unknown") : ""
                color: root.connected ? Colors.on_primary : Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
                font.bold: root.connected
                elide: Text.ElideRight
            }

            Text {
                text: root.busy ? "connecting..."
                    : root.connected ? "connected"
                    : root.stale ? (root.known ? "saved" : "out of range — tap to rescan")
                    : root.known ? "saved"
                    : root.secure ? "secured" : "open"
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

            IconButton {
                barHeight: root.barHeight
                glyph: "\u{f0450}"
                visible: root.connected && !root.stale
                onActivated: root.reconnectRequested()
            }

            IconButton {
                barHeight: root.barHeight
                glyph: "\u{f03eb}"
                visible: (root.connected || root.known) && !root.stale
                onActivated: root.editRequested()
            }

            IconButton {
                barHeight: root.barHeight
                glyph: "\u{f01b4}"
                tint: Colors.error
                visible: root.known && !root.stale
                onActivated: root.forgetRequested()
            }
        }
    }
}
