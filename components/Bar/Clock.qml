import QtQuick
import Quickshell
import qs.services

Text {
    id: root

    required property int barHeight
    property string timeFormat: "HH:mm"
    property color textColor: Colors.on_surface

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    text: Qt.formatDateTime(clock.date, root.timeFormat)
    color: root.textColor
    font.pixelSize: Math.round(root.barHeight * 0.42)
    font.bold: true
}
