import QtQuick
import Quickshell
import qs.services

Text {
    id: root

    required property int barHeight
    property string timeFormat: "HH:mm"
    property color textColor: Colors.on_surface

    signal clicked

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    text: Qt.formatDateTime(clock.date, root.timeFormat)
    color: hover.containsMouse ? Colors.primary : root.textColor
    font.pixelSize: Math.round(root.barHeight * 0.42)
    font.bold: true

    Behavior on color {
        ColorAnimation { duration: 150 }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
