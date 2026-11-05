import QtQuick
import Quickshell
import qs.services

Item {
    id: root

    required property int barHeight
    property string timeFormat: "HH:mm"
    property color textColor: Colors.on_surface

    signal clicked

    implicitWidth: clockText.implicitWidth + 20
    implicitHeight: barHeight

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: Radii.pill(height)
        color: hover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent"

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 150 }
        }
    }

    Text {
        id: clockText
        anchors.centerIn: parent
        text: Qt.formatDateTime(clock.date, root.timeFormat)
        color: root.textColor
        font.family: Fonts.fixed
        font.pixelSize: Math.round(root.barHeight * 0.42 * Settings.fontScale)
        font.bold: true

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 150 }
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
