import QtQuick
import qs.services

Rectangle {
    id: root

    required property int barHeight
    property string glyph: ""
    property string iconSource: ""
    readonly property bool isSvg: root.iconSource !== ""
    property color tint: Colors.on_surface_variant
    property real sizeFactor: 1.0

    signal activated

    implicitWidth: Math.round(barHeight * 0.7 * sizeFactor)
    implicitHeight: Math.round(barHeight * 0.7 * sizeFactor)
    radius: height / 2
    color: hover.containsMouse ? Colors.surface_container_highest : "transparent"

    Text {
        anchors.centerIn: parent
        visible: !root.isSvg
        text: root.glyph
        color: root.tint
        font.family: Fonts.icons
        font.pixelSize: Math.round(root.barHeight * 0.38 * root.sizeFactor * Settings.fontScale)
    }

    TintedIcon {
        anchors.centerIn: parent
        visible: root.isSvg
        width: Math.round(root.barHeight * 0.5 * root.sizeFactor * Settings.iconScale)
        height: width
        path: root.iconSource
        tint: root.tint
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activated()
    }
}
