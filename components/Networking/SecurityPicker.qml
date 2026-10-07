import QtQuick
import Quickshell.Networking
import qs.services

Item {
    id: root

    required property int barHeight
    property string label: "security"
    property int value: WifiSecurityType.Wpa2Psk

    signal picked(int value)

    readonly property var options: [
        { key: WifiSecurityType.Open, label: "none" },
        { key: WifiSecurityType.WpaPsk, label: "wpa" },
        { key: WifiSecurityType.Wpa2Psk, label: "wpa2" },
        { key: WifiSecurityType.Sae, label: "sae" }
    ]

    property bool open: false

    readonly property int labelHeight: Math.round(barHeight * 0.5)
    readonly property int boxHeight: Math.round(barHeight * 0.86)

    implicitHeight: labelHeight + boxHeight
    implicitWidth: 160

    // Lift the whole picker (and its dropdown) above later siblings in the
    // parent Column, otherwise they draw on top of the open menu.
    z: root.open ? 100 : 0

    function labelOf(key: int): string {
        for (const o of options)
            if (o.key === key)
                return o.label;
        return "wpa2";
    }

    Text {
        id: labelText
        anchors.left: parent.left
        anchors.top: parent.top
        text: root.label
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
    }

    Rectangle {
        id: box
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: labelText.bottom
        anchors.topMargin: 6
        height: root.boxHeight
        radius: height / 2
        color: Colors.surface_container_high
        border.width: 1
        border.color: root.open ? Colors.primary : Colors.outline_variant

        Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 12
            text: root.labelOf(root.value)
          color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: 12
            text: "\u{f0140}"
            rotation: root.open ? 180 : 0
            color: Colors.on_surface_variant
            font.family: Fonts.icons
            font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)

            Behavior on rotation {
                enabled: Settings.animationsEnabled
                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.open = !root.open
        }
    }

    Rectangle {
        id: dropdown
        visible: root.open
        z: 10
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: box.bottom
        anchors.topMargin: 4
        implicitHeight: list.implicitHeight + 8
        height: implicitHeight
        radius: 10
        color: Colors.surface_container_highest
        border.width: 1
        border.color: Colors.outline_variant

        Column {
            id: list
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            Repeater {
                model: root.options
                Rectangle {
                    required property var modelData
                    width: list.width
                    height: Math.round(root.barHeight * 0.78)
                    radius: height / 2
                    color: (itemHover.containsMouse || modelData.key === root.value)
                        ? Colors.surface_container_high : "transparent"

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        text: modelData.label
 color: modelData.key === root.value ? Colors.primary : Colors.on_surface
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
                    }

                    MouseArea {
                        id: itemHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.picked(modelData.key);
                            root.open = false;
                        }
                    }
                }
            }
        }
    }
}
