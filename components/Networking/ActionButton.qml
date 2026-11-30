import QtQuick
import qs.services

Rectangle {
    id: root

    required property int barHeight
    property string label: ""
    property bool accent: false
    // Destructive action (forget/delete): error-tinted label and border.
    property bool danger: false

    // Exposed so a parent row can keep its own hover state layer while the
    // pointer is over this button (overlapping MouseAreas: the button takes
    // hover delivery, the row's own containsMouse goes false).
    readonly property bool hovered: hover.containsMouse

    signal activated

    implicitWidth: Math.max(text.implicitWidth + 32, Math.round(barHeight * 2.4))
    implicitHeight: Math.round(barHeight * 0.9)
    radius: Radii.pill(height)
    color: root.accent
        ? (hover.containsMouse ? Qt.lighter(Colors.primary, 1.18) : Colors.primary)
        : (hover.containsMouse ? Settings.innerSurface(Colors.surface_container_highest) : Settings.innerSurface(Colors.surface_container_high))
    border.width: 1
    border.color: root.danger ? Colors.error
        : root.accent ? Colors.primary : Colors.outline_variant

    Behavior on color {
        enabled: Settings.animationsEnabled
        ColorAnimation { duration: 140; easing.type: Easing.InOutQuad }
    }

    Text {
        id: text
        anchors.centerIn: parent
        text: root.label
        color: root.danger ? Colors.error
            : root.accent ? Colors.on_primary : Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
        font.bold: root.accent
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activated()
    }
}
