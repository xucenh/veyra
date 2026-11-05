import QtQuick
import Quickshell.Widgets
import qs.services

Item {
    id: root

    property string source: ""
    property bool selected: false

    ClippingRectangle {
        anchors.fill: parent
        radius: Radii.fixed(Math.round(root.height * 0.05))
        color: Settings.innerSurface(Colors.surface_container_highest)
        border.width: root.selected ? 3 : 1
        border.color: root.selected ? Colors.primary
            : Qt.rgba(Colors.outline_variant.r, Colors.outline_variant.g,
                      Colors.outline_variant.b, 0.5)

        Behavior on border.color {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 180 }
        }

        Image {
            anchors.fill: parent
            source: root.source
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            // no global pixmap cache: decoded thumbs are freed with the tile
            cache: false
            sourceSize.width: Math.round(root.width * 2)
            sourceSize.height: Math.round(root.height * 2)
            opacity: root.selected ? 1 : 0.7

            Behavior on opacity {
                enabled: Settings.animationsEnabled
                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
            }
        }
    }
}
