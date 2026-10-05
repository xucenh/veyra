import QtQuick
import qs.services

Item {
    id: root

    required property int barHeight
    property bool open: false

    signal clicked

    readonly property string label: Media.hasTrack
        ? Media.title + " \u2014 " + Media.artist : "nothing playing"

    implicitWidth: row.implicitWidth + 20
    implicitHeight: barHeight

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: height / 2
        color: hover.containsMouse || root.open
            ? Colors.surface_container_high : "transparent"

        Behavior on color {
            ColorAnimation { duration: 150 }
        }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8

        Item {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(root.barHeight * 0.52)
            height: width

            Rectangle {
                anchors.fill: parent
                radius: height / 2
                color: Colors.surface_container_highest
                visible: Media.artUrl === ""

                Text {
                    anchors.centerIn: parent
                    text: Media.isPlaying ? "\u{f040a}" : "\u{f075a}"
                    color: Media.isPlaying ? Colors.primary : Colors.on_surface_variant
                    font.family: "IosevkaTerm Nerd Font"
                    font.pixelSize: Math.round(root.barHeight * 0.32)
                }
            }

            Image {
                anchors.fill: parent
                visible: Media.artUrl !== ""
                source: Media.artUrl
                fillMode: Image.PreserveAspectCrop
                smooth: true
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, 320)
            text: root.label
            color: hover.containsMouse ? Colors.primary : Colors.on_surface
            font.pixelSize: Math.round(root.barHeight * 0.36)
            elide: Text.ElideRight

            Behavior on color {
                ColorAnimation { duration: 150 }
            }
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                Media.toggle();
            else
                root.clicked();
        }
    }
}
