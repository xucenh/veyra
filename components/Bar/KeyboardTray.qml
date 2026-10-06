import QtQuick
import qs.services

Item {
    id: root

    required property int barHeight
    signal clicked

    implicitWidth: layoutText.implicitWidth + 20
    implicitHeight: barHeight

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: height / 2
        color: hover.containsMouse ? Colors.surface_container_high : "transparent"
    }

    Text {
        id: layoutText
        anchors.centerIn: parent
        text: KeyboardLayout.layout
        color: Colors.on_surface
        font.family: Fonts.fixed
        font.pixelSize: Math.round(root.barHeight * 0.42)
        font.bold: true

        Behavior on color {
            ColorAnimation { duration: 150 }
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            KeyboardLayout.cycle();
            root.clicked();
        }
    }
}
