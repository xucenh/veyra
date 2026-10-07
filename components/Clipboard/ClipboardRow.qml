import QtQuick
import qs.services

// One clipboard entry in the list: a leading glyph (image vs text), the snippet
// for text rows, or the literal word "image" for image rows.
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

    Text {
        id: icon
        anchors.left: parent.left
        anchors.leftMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        text: root.entry && root.entry.ctype === "image" ? "\u{f03e}" : "\u{f0f0e}"
        color: root.selected ? Colors.on_primary : Colors.on_surface_variant
        font.family: Fonts.icons
        font.pixelSize: Math.round(14 * Settings.fontScale)
    }

    Text {
        anchors.left: icon.right
        anchors.leftMargin: 10
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        text: root.entry
            ? (root.entry.ctype === "image" ? "image" : (root.entry.snippet || "(empty)"))
            : ""
        color: root.selected ? Colors.on_primary : Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(14 * Settings.fontScale)
        elide: Text.ElideRight
    }
}
