import QtQuick
import qs.services

Item {
    id: root

    required property int barHeight
    signal clicked

    readonly property string icon: {
        if (BluetoothStatus.blocked)
            return "\u{f00b2}";
        if (!BluetoothStatus.enabled)
            return "\u{f00af}";
        if (BluetoothStatus.connectedCount > 0)
            return BluetoothStatus.iconFor(BluetoothStatus.connectedDevices[0]);
        return "\u{f00af}";
    }

    readonly property color tint: {
        if (BluetoothStatus.blocked)
            return Colors.error;
        if (!BluetoothStatus.enabled)
            return Colors.on_surface_variant;
        if (BluetoothStatus.connectedCount > 0)
            return Colors.primary;
        return Colors.on_surface;
    }

    readonly property bool shown: BluetoothStatus.enabled

    implicitWidth: shown ? Math.round(barHeight * 0.72) + 12 : 0
    implicitHeight: barHeight
    visible: shown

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
