import QtQuick
import Quickshell.Widgets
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
        radius: Radii.pill(height)
        color: hover.containsMouse || root.open
            ? Settings.innerSurface(Colors.surface_container_high) : "transparent"

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 150 }
        }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8

        ClippingRectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(root.barHeight * 0.52)
            height: width
            radius: Radii.pill(height)
            color: Settings.innerSurface(Colors.surface_container_highest)

            Text {
                anchors.centerIn: parent
                visible: Media.artUrl === ""
                text: Media.isPlaying ? "\u{f040a}" : "\u{f075a}"
                color: Media.isPlaying ? Colors.primary : Colors.on_surface_variant
                font.family: Fonts.icons
                font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
            }

            Image {
                anchors.fill: parent
                visible: Media.artUrl !== ""
                source: Media.artUrl
                fillMode: Image.PreserveAspectCrop
                smooth: true
                // Album art can be 3000x3000; decode at tile size or one cover
                // costs tens of MB of pixmap memory for a 36 px thumbnail.
                sourceSize.width: Math.max(1, Math.round(width))
                sourceSize.height: Math.max(1, Math.round(height))
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, 320)
            text: root.label
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
            elide: Text.ElideRight

            Behavior on color {
                enabled: Settings.animationsEnabled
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
