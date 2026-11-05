import QtQuick
import Quickshell.Networking
import qs.services

Rectangle {
    id: root

    required property var network
    required property int barHeight
    // True for cached (last-scan) entries: plain snapshot data with no live
    // object, so edit/forget/reconnect are unavailable. Tapping one rescans
    // and connects once the network reappears (handled by NetworkPanel).
    property bool stale: false

    signal connectRequested
    signal editRequested
    signal forgetRequested

    // Double negation on the WHOLE expression: cached rows are plain snapshot
    // objects without these keys, and `!!network && network.connected` returns
    // `undefined` for them (QML warns "Unable to assign [undefined] to bool").
    readonly property bool connected: !!(network && network.connected)
    readonly property bool known: !!(network && network.known)
    readonly property bool busy: !!(network && network.stateChanging)
    readonly property bool secure: !!network && network.security !== WifiSecurityType.Open
    readonly property real strength: {
        if (!network)
            return 0;
        // Live WifiNetwork exposes signalStrength; cached snapshot entries
        // (plain data) carry the last-seen value as `strength`.
        if (network.signalStrength !== undefined)
            return network.signalStrength;
        return network.strength || 0;
    }

    implicitHeight: Math.round(barHeight * 1.05)
    radius: Radii.pill(height)
    // Hover state layer stays on while the pointer is over one of the action
    // buttons too (overlapping MouseAreas: the button takes hover delivery, so
    // rowHover.containsMouse drops to false). Connected rows are permanently
    // primary and ignore it.
    color: root.connected ? Colors.primary
        : (rowHover.containsMouse || editButton.hovered || forgetButton.hovered)
            ? Settings.innerSurface(Colors.surface_container_high)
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
                id: editButton
                barHeight: root.barHeight
                glyph: "\u{f03eb}"
                // On the primary (connected) row the default muted tint is
                // nearly invisible; on_primary + a translucent state layer keep
                // it readable.
                tint: root.connected ? Colors.on_primary : Colors.on_surface_variant
                hoverColor: root.connected
                    ? Qt.rgba(Colors.on_primary.r, Colors.on_primary.g, Colors.on_primary.b, 0.12)
                    : Settings.innerSurface(Colors.surface_container_highest)
                visible: (root.connected || root.known) && !root.stale
                onActivated: root.editRequested()
            }

            IconButton {
                id: forgetButton
                barHeight: root.barHeight
                glyph: "\u{f01b4}"
                tint: root.connected ? Colors.on_primary : Colors.error
                hoverColor: root.connected
                    ? Qt.rgba(Colors.on_primary.r, Colors.on_primary.g, Colors.on_primary.b, 0.12)
                    : Settings.innerSurface(Colors.surface_container_highest)
                visible: root.known && !root.stale
                onActivated: root.forgetRequested()
            }
        }
    }
}
