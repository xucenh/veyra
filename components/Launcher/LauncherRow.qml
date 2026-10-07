import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.services

// One launcher row: application icon + name. Selection colours come from the
// panel (surface background, primary fill, on_primary text).
Item {
    id: root

    required property var entry
    property bool selected: false

    readonly property int rowHeight: Math.round(36 * 1.1)

    implicitHeight: rowHeight

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: root.selected ? Colors.primary : "transparent"

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 120 }
        }
    }

    IconImage {
        id: icon
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        implicitSize: 22
        source: root.entry && root.entry.icon
            ? Quickshell.iconPath(root.entry.icon, true) : ""
        smooth: true
        visible: source !== "" && status !== Image.Error
    }

    Text {
        anchors.left: icon.visible ? icon.right : parent.left
        anchors.leftMargin: icon.visible ? 10 : 8
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        text: root.entry ? (root.entry.name || root.entry.id) : ""
        color: root.selected ? Colors.on_primary : Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(14 * Settings.fontScale)
        elide: Text.ElideRight
    }
}
