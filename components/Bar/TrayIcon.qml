import QtQuick
import Quickshell.Services.SystemTray
import qs.services

Item {
    id: root

    required property int barHeight
    property bool open: false

    signal clicked

    readonly property int count: SystemTray.items.values.length
    readonly property bool visibleIcon: count > 0

    implicitWidth: visibleIcon ? Math.round(barHeight * 0.72) + 12 : 0
    implicitHeight: barHeight
    visible: visibleIcon

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: Radii.pill(height)
        color: hover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent"
    }

    Text {
        anchors.centerIn: parent
        text: "\u{f0140}"
        color: Colors.on_surface
        font.family: Fonts.icons
        font.pixelSize: Math.round(root.barHeight * 0.5 * Settings.fontScale)
        rotation: root.open ? 180 : 0

        Behavior on rotation {
            enabled: Settings.animationsEnabled
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
