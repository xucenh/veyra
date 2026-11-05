import QtQuick
import qs.services

Rectangle {
    id: root

    required property int barHeight
    property bool checked: false

    signal toggled

    implicitWidth: Math.round(barHeight * 1.05)
    implicitHeight: Math.round(barHeight * 0.56)
    radius: Radii.pill(height)
    color: root.checked ? Colors.primary : Settings.innerSurface(Colors.surface_container_highest)
    opacity: enabled ? 1 : 0.5

    Behavior on color {
        enabled: Settings.animationsEnabled
        ColorAnimation { duration: 180; easing.type: Easing.InOutQuad }
    }

    Rectangle {
        width: parent.height - 6
        height: width
        radius: Radii.pill(height)
        y: 3
        x: root.checked ? parent.width - width - 3 : 3
        color: root.checked ? Colors.on_primary : Colors.outline

        Behavior on x {
            enabled: Settings.animationsEnabled
            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        enabled: root.enabled
        onClicked: {
            root.checked = !root.checked;
            root.toggled();
        }
    }
}
