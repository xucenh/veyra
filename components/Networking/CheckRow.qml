import QtQuick
import qs.services

Rectangle {
    id: root

    required property int barHeight
    property string label: ""
    property bool checked: false

    signal toggled

    // Guards against double delivery of a single physical click (switch
    // bounce, touch+mouse duplicate events): a second activation inside the
    // window is dropped. A lone MouseArea cannot emit twice by itself, so any
    // repeat this fast is a duplicate, never an intentional second toggle.
    property double lastToggleMs: 0

    implicitHeight: Math.round(barHeight * 0.86)
    radius: Radii.pill(height)
    color: hover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent"
    // Item.enabled is used as-is: a locked row (e.g. effects in power-saver, an
    // inherited profile key) dims and ignores clicks.
    opacity: root.enabled ? 1 : 0.4

    Row {
        anchors.fill: parent
        anchors.leftMargin: 4
        spacing: 10

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(root.barHeight * 0.44)
            height: width
            radius: Radii.pill(width)
            color: root.checked ? Colors.primary : "transparent"
            border.width: 2
            border.color: root.checked ? Colors.primary : Colors.outline

            Behavior on color {
                enabled: Settings.animationsEnabled
                ColorAnimation { duration: 150 }
            }

            Text {
                anchors.centerIn: parent
                visible: root.checked
                text: "\u{f012c}"
                color: Colors.on_primary
                font.family: Fonts.icons
                font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.enabled
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: {
            const now = Date.now();
            if (now - root.lastToggleMs < 250)
                return;
            root.lastToggleMs = now;
            root.toggled();
        }
    }
}
