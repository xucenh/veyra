import QtQuick
import qs.services
import qs.components.Networking

Item {
    id: root

    required property int barHeight
    signal clicked

    readonly property string icon: NetStatus.trayIcon

    readonly property color tint: {
        if (NetStatus.status === "wifi-off")
            return Colors.on_surface_variant;
        return Colors.on_surface;
    }

    implicitWidth: Math.round(barHeight * 0.72) + 12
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

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
