import QtQuick
import qs.services

PopupBase {
    id: root

    contentWidth: 260
    contentHeight: 160

    Column {
        anchors.centerIn: parent
        spacing: 8

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "panel"
            color: Colors.on_surface
            font.pixelSize: 18
            font.bold: true
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "random bottom"
            color: Colors.on_surface_variant
            font.pixelSize: 13
        }
    }
}
