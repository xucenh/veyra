import QtQuick
import qs.services

// Mullvad section row in the network panel: status + connect/disconnect, and a
// tap anywhere else opens the full page (MullvadPage).
Rectangle {
    id: root

    required property int barHeight
    // Keyboard cursor (vim j/k in the network panel): see NetworkRow.
    property bool selected: false

    signal openRequested
    signal toggleRequested

    implicitHeight: Math.round(barHeight * 1.05)
    radius: Radii.pill(height)
    border.width: root.selected ? 1 : 0
    // Tertiary, matching NetworkRow's cursor ring.
    border.color: Colors.tertiary
    color: rowHover.containsMouse || power.hovered || openButton.hovered
        ? Settings.innerSurface(Colors.surface_container_high) : "transparent"

    MouseArea {
        id: rowHover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.openRequested()
    }

    Row {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 6
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(root.barHeight * 0.44)
            text: "\u{f132}"
            color: Mullvad.connected ? Colors.primary : Colors.on_surface_variant
            font.family: Fonts.icons
            font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.iconScale * Settings.fontScale)
            horizontalAlignment: Text.AlignHCenter
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x - actions.width - 8
            spacing: 1

            Text {
                width: parent.width
                text: "mullvad vpn"
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
                elide: Text.ElideRight
            }

            Text {
                width: parent.width
                text: Mullvad.connected && Mullvad.relay !== ""
                    ? Mullvad.relay : Mullvad.stateLabel
                color: Mullvad.connected ? Colors.primary : Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                elide: Text.ElideRight
            }
        }

        Row {
            id: actions
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Spinner {
                anchors.verticalCenter: parent.verticalCenter
                visible: Mullvad.busy
                barHeight: root.barHeight
                tint: Colors.tertiary
            }

            IconButton {
                id: power
                anchors.verticalCenter: parent.verticalCenter
                visible: !Mullvad.busy
                barHeight: root.barHeight
                glyph: "\u{f011}"
                tint: Mullvad.connected ? Colors.primary : Colors.on_surface_variant
                onActivated: root.toggleRequested()
            }

            IconButton {
                id: openButton
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                glyph: "\u{f0142}"
                onActivated: root.openRequested()
            }
        }
    }
}
