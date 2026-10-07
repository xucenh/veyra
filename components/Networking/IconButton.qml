import QtQuick
import qs.services

Rectangle {
    id: root

    required property int barHeight
    property string glyph: ""
    property color tint: Colors.on_surface_variant
    property real sizeFactor: 1.0

    signal activated

    implicitWidth: Math.round(barHeight * 0.7 * sizeFactor)
    implicitHeight: Math.round(barHeight * 0.7 * sizeFactor)
    radius: height / 2
    color: hover.containsMouse ? Colors.surface_container_highest : "transparent"

    Text {
        anchors.centerIn: parent
        text: root.glyph
        color: root.tint
        font.family: Fonts.icons
        font.pixelSize: Math.round(root.barHeight * 0.38 * root.sizeFactor * Settings.fontScale)
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activated()
    }
}
