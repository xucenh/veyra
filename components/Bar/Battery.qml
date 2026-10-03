import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.services

Item {
    id: root

    required property int barHeight
    property bool open: false

    signal clicked

    readonly property var device: UPower.displayDevice
    readonly property bool ready: !!device && device.ready
    readonly property real percentage: ready ? device.percentage * 100 : 0
    readonly property int state: device ? device.state : UPowerDeviceState.Unknown

    readonly property bool onAc: !UPower.onBattery
    readonly property bool charging: state === UPowerDeviceState.Charging || state === UPowerDeviceState.PendingCharge

    readonly property string icon: {
        if (onAc)
            return charging ? "\udb80\udc84" : "\u{f1e6}";
        if (percentage >= 90)
            return "\u{f0082}";
        if (percentage >= 80)
            return "\u{f0081}";
        if (percentage >= 60)
            return "\u{f007f}";
        if (percentage >= 50)
            return "\u{f007e}";
        if (percentage >= 30)
            return "\u{f007c}";
        if (percentage >= 20)
            return "\u{f007b}";
        if (percentage >= 10)
            return "\u{f007a}";
        return "\u{f0083}";
    }

    readonly property color tint: onAc ? Colors.primary : Colors.on_surface

    implicitWidth: content.implicitWidth + 16
    implicitHeight: barHeight

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: height / 2
        color: (hover.containsMouse || root.open)
            ? Colors.surface_container_high : "transparent"

        Behavior on color {
            ColorAnimation { duration: 150 }
        }
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: 4

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.icon
            color: root.tint
            font.family: "IosevkaTerm Nerd Font"
            font.pixelSize: Math.round(root.barHeight * 0.5)

            Behavior on color {
                ColorAnimation {
                    duration: 220
                    easing.type: Easing.InOutQuad
                }
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Math.round(root.percentage) + "%"
            color: root.tint
            font.pixelSize: Math.round(root.barHeight * 0.4)
            font.bold: true

            Behavior on color {
                ColorAnimation {
                    duration: 220
                    easing.type: Easing.InOutQuad
                }
            }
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