import QtQuick
import qs.services

// One settings section card: rounded container + bold title + caller content.
// Fully rounded (radius 24) + Material roles per the design rule.
Rectangle {
    id: root

    property string title: ""
    default property alias content: col.data

    color: Settings.innerSurface(Colors.surface_container_low)
    radius: Radii.fixed(24)
    implicitHeight: col.implicitHeight + 32

    Column {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 16
        spacing: 10

        Text {
            width: parent.width
            text: root.title
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(Settings.barHeight * 0.42 * Settings.fontScale)
            font.bold: true
        }
    }
}
