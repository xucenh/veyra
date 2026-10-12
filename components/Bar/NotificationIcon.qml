import QtQuick
import qs.services

// Bell button in the bar, immediately right of the clock (center of the bar).
Item {
    id: root

    required property int barHeight
    property bool open: false

    signal clicked

    implicitWidth: Math.round(barHeight * 0.72) + 10
    implicitHeight: barHeight

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: height / 2
        color: hover.containsMouse ? Colors.surface_container_high : "transparent"
    }

    Text {
        anchors.centerIn: parent
        text: Notifications.doNotDisturb ? "\u{f1f6}" : "\u{f0f3}"
        color: Notifications.doNotDisturb ? Colors.on_surface_variant : Colors.on_surface
        font.family: Fonts.icons
        font.pixelSize: Math.round(root.barHeight * 0.46 * Settings.fontScale)

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 150 }
        }
    }

    Rectangle {
        visible: Notifications.unread > 0
        width: Math.max(height, badge.width + 8)
        height: Math.round(root.barHeight * 0.34)
        radius: height / 2
        color: Colors.error
        anchors.right: parent.right
        anchors.rightMargin: Math.round(root.barHeight * 0.08)
        anchors.top: parent.top
        anchors.topMargin: Math.round(root.barHeight * 0.06)

        Text {
            id: badge
            anchors.centerIn: parent
            text: Notifications.unread > 99 ? "99+" : String(Notifications.unread)
            color: Colors.on_error
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.24 * Settings.fontScale)
            font.bold: true
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: root.clicked()
    }
}
