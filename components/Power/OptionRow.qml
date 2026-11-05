import QtQuick
import qs.services

// One selectable row used for both the power-mode radios and the fan toggle.
// Acts like a radio button but has no radio widget: the whole button's
// background turns `primary` when selected, transparent otherwise.
Rectangle {
    id: root

    required property int barHeight
    property string glyph: ""
    property string label: ""
    property string trailing: ""
    property bool selected: false

    signal activated

    implicitHeight: Math.round(barHeight * 1.02)
    radius: Radii.pill(height)
    opacity: enabled ? 1 : 0.5
    color: root.selected
        ? Colors.primary
        : (hover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent")

    Behavior on color {
        enabled: Settings.animationsEnabled
        ColorAnimation { duration: 150 }
    }

    Row {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        spacing: 10

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.glyph !== ""
            text: root.glyph
            color: root.selected ? Colors.on_primary : Colors.on_surface
            font.family: Fonts.icons
            font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)

            Behavior on color {
                enabled: Settings.animationsEnabled
                ColorAnimation { duration: 150 }
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x
                - (trailingText.visible ? trailingText.width + 12 : 0)
            text: root.label
            color: root.selected ? Colors.on_primary : Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
            font.bold: root.selected
            elide: Text.ElideRight

            Behavior on color {
                enabled: Settings.animationsEnabled
                ColorAnimation { duration: 150 }
            }
        }

        Text {
            id: trailingText
            anchors.verticalCenter: parent.verticalCenter
            visible: root.trailing !== ""
            text: root.trailing
            color: root.selected ? Colors.on_primary : Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)

            Behavior on color {
                enabled: Settings.animationsEnabled
                ColorAnimation { duration: 150 }
            }
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        enabled: root.enabled
        onClicked: root.activated()
    }
}