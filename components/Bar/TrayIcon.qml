import QtQuick
import Quickshell.Services.SystemTray
import qs.services

Item {
    id: root

    required property int barHeight
    property bool open: false

    signal clicked

    readonly property int count: SystemTray.items.values.length

    implicitWidth: Math.round(barHeight * 0.72) + 12
    implicitHeight: barHeight

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: height / 2
        color: hover.containsMouse ? Colors.surface_container_high : "transparent"
    }

    Text {
        anchors.centerIn: parent
        text: "\u{f0140}"
        color: Colors.on_surface
        font.family: "IosevkaTerm Nerd Font"
        font.pixelSize: Math.round(root.barHeight * 0.5)
        rotation: root.open ? 180 : 0

        Behavior on rotation {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
    }

    Rectangle {
        visible: root.count > 0
        width: Math.round(root.barHeight * 0.13)
        height: width
        radius: width / 2
        color: Colors.primary
        anchors.right: parent.right
        anchors.rightMargin: Math.round(root.barHeight * 0.15)
        anchors.top: parent.top
        anchors.topMargin: Math.round(root.barHeight * 0.13)
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
