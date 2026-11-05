import QtQuick
import qs.services
import qs.components.Networking

// Bell button in the bar, immediately right of the clock (center of the bar).
Item {
    id: root

    required property int barHeight
    property bool open: false

    signal clicked

    readonly property string icon: Notifications.stateIcon
    readonly property color tint: Notifications.doNotDisturb ? Colors.on_surface_variant : Colors.on_surface

    implicitWidth: Math.round(barHeight * 0.72) + 10
    implicitHeight: barHeight

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: Radii.pill(height)
        color: hover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent"
    }

    TintedIcon {
        anchors.centerIn: parent
        width: Math.round(root.barHeight * 0.506 * Settings.iconScale)
        height: width
        path: root.icon
        tint: root.tint

        Behavior on tint {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 200; easing.type: Easing.InOutQuad }
        }
    }

    Rectangle {
        visible: Notifications.unread > 0
        width: Math.max(height, badge.width + 8)
        height: Math.round(root.barHeight * 0.34)
        radius: Radii.pill(height)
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
