import QtQuick
import qs.services

Item {
    id: root

    required property int barHeight
    signal clicked

    readonly property string icon: {
        switch (NetStatus.status) {
        case "wired":
            return "\u{f0200}";
        case "wifi-off":
            return "\u{f05aa}";
        case "wifi":
            return NetStatus.wifiConnected
                ? NetStatus.strengthIcon(NetStatus.wifiDevice.signalStrength)
                : "\u{f05a9}";
        default:
            return "\u{f05a9}";
        }
    }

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
        radius: height / 2
        color: hover.containsMouse ? Colors.surface_container_high : "transparent"
    }

    Text {
        anchors.centerIn: parent
        text: root.icon
        color: root.tint
        font.family: "IosevkaTerm Nerd Font"
        font.pixelSize: Math.round(root.barHeight * 0.46)

        Behavior on color {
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
