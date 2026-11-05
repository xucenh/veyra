import QtQuick
import qs.services

Rectangle {
    id: root

    required property int barHeight
    property string dayLabel: ""
    property bool inMonth: true
    property bool isToday: false
    property bool isSelected: false

    signal clicked

    implicitWidth: Math.round(barHeight * 1.05)
    implicitHeight: implicitWidth
    radius: Radii.pill(height)

    color: {
        if (root.isSelected)
            return Colors.primary;
        if (root.isToday)
            return Colors.primary_container;
        return hover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent";
    }

    Text {
        anchors.centerIn: parent
        text: root.dayLabel
        color: {
            if (root.isSelected)
                return Colors.on_primary;
            if (root.isToday)
                return Colors.on_primary_container;
            return root.inMonth ? Colors.on_surface : Colors.on_surface_variant;
        }
        opacity: root.inMonth ? 1 : 0.4
        font.family: Fonts.fixed
        font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
        font.bold: root.isToday || root.isSelected
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
