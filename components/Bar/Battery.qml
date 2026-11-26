import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.services
import qs.components.Networking

Item {
    id: root

    required property int barHeight
    property bool open: false
    // Island mode shows the bare glyph: the resting pill is too narrow for the
    // percentage, so the label becomes optional (a hidden Row child is skipped
    // by the layout, so the item shrinks to the icon).
    property bool showLabel: true

    signal clicked

    readonly property var device: UPower.displayDevice
    readonly property bool ready: !!device && device.ready
    readonly property real percentage: ready ? device.percentage * 100 : 0
    readonly property int state: device ? device.state : UPowerDeviceState.Unknown

    readonly property bool onAc: !UPower.onBattery
    readonly property bool charging: state === UPowerDeviceState.Charging || state === UPowerDeviceState.PendingCharge

    readonly property string icon: Power.batteryIcon(percentage, charging, onAc, ready)

    readonly property color tint: (root.ready && root.percentage < 20) ? Colors.error : Colors.on_surface

    implicitWidth: content.implicitWidth + 16
    implicitHeight: barHeight

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.round(root.barHeight * 0.14)
        radius: Radii.pill(height)
        color: (hover.containsMouse || root.open)
            ? Settings.innerSurface(Colors.surface_container_high) : "transparent"

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 150 }
        }
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: 4

        TintedIcon {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(root.barHeight * 0.79 * Settings.iconScale)
            height: width
            path: root.icon
            tint: root.tint

            Behavior on tint {
                enabled: Settings.animationsEnabled
                ColorAnimation {
                    duration: 220
                    easing.type: Easing.InOutQuad
                }
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.showLabel
            text: Math.round(root.percentage) + "%"
            color: root.tint
            font.family: Fonts.fixed
            font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
            font.bold: true

            Behavior on color {
                enabled: Settings.animationsEnabled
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