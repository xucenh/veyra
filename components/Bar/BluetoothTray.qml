import QtQuick
import qs.services
import qs.components.Networking

Item {
    id: root

    required property int barHeight
    signal clicked

    readonly property string icon: BluetoothStatus.stateIcon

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
