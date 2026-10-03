import QtQuick
import qs.services
import qs.components.Networking

// Media player block. UI placeholder only — no Mpris wiring yet. Shows an
// album-art placeholder, title/artist lines, a seek bar, and transport buttons.
// Replace the static text and ignore the button signals when the real player
// lands.
Item {
    id: root

    required property int barHeight
    // Taller than one bar: the block sits beside a 2-row tile grid, so the art
    // is scaled up to read as a peer of the control tiles.
    implicitHeight: art.height

    signal previous
    signal playPause
    signal next

    Rectangle {
        id: art
        width: Math.round(root.barHeight * 2.4)
        height: width
        radius: 16
        color: Colors.surface_container_highest

        Text {
            anchors.centerIn: parent
            text: "\u{f075a}"
            color: Colors.on_surface_variant
            font.family: "IosevkaTerm Nerd Font"
            font.pixelSize: Math.round(root.barHeight * 0.9)
        }
    }

    Column {
        anchors.left: art.right
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 7

        Text {
            width: parent.width
            text: "No media playing"
            color: Colors.on_surface
            font.pixelSize: Math.round(root.barHeight * 0.42)
            font.bold: true
            elide: Text.ElideRight
        }

        Text {
            width: parent.width
            text: "—"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.32)
            elide: Text.ElideRight
        }

        // Seek bar (static placeholder).
        Rectangle {
            width: parent.width
            height: 5
            radius: height / 2
            color: Colors.surface_container_highest

            Rectangle {
                width: parent.width * 0.35
                height: parent.height
                radius: parent.radius
                color: Colors.primary
            }
        }

        Row {
            spacing: 8

            IconButton {
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f04ae}"
                onActivated: root.previous()
            }

            IconButton {
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f040a}"
                tint: Colors.primary
                onActivated: root.playPause()
            }

            IconButton {
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f04ad}"
                onActivated: root.next()
            }
        }
    }
}
