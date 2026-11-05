import QtQuick
import qs.services
import qs.components.Networking

// Reusable square control-center tile. Left click = toggle/cycle (primary
// action), right click = secondary action (e.g. network: open panel).
// Selected state uses the Material selection role (`primary` bg + `on_primary`
// glyph), idle uses a container fill with a state-layer hover tint.
//
// No label: state is shown by the glyph + colour. An optional `detail` line
// (e.g. the connected wifi/bluetooth device name) sits under the icon.
Rectangle {
    id: root

    required property int barHeight
    property string glyph: ""
    property string iconSource: ""
    readonly property bool isSvg: root.iconSource !== ""
    property string detail: ""
    property bool active: false
    property bool interactive: true

    signal activated
    signal secondaryActivated

    readonly property bool hasDetail: root.detail !== ""

    radius: Radii.fixed(24)
    color: root.active ? Colors.primary : (hover.containsMouse ? Settings.innerSurface(Colors.surface_container_highest) : Settings.innerSurface(Colors.surface_container_high))
    opacity: root.interactive ? 1 : 0.6

    Behavior on color {
        enabled: Settings.animationsEnabled
        ColorAnimation {
            duration: 150
        }
    }

    TintedIcon {
        id: svgIcon
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        visible: root.isSvg
        width: Math.round(parent.height * 0.54 * Settings.iconScale)
        height: width
        path: root.iconSource
        tint: root.active ? Colors.on_primary : Colors.on_surface
    }

    Text {
        id: glyphText
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        visible: !root.isSvg
        text: root.glyph
        color: root.active ? Colors.on_primary : Colors.on_surface
        font.family: Fonts.icons
        font.pixelSize: Math.round(parent.height * 0.324 * Settings.fontScale)

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation {
                duration: 150
            }
        }

        Behavior on text {
            enabled: Settings.animationsEnabled
            SequentialAnimation {
                NumberAnimation {
                    target: glyphText
                    property: "opacity"
                    to: 0
                    duration: 90
                }
                PropertyAction {}
                NumberAnimation {
                    target: glyphText
                    property: "opacity"
                    to: 1
                    duration: 90
                }
            }
        }
    }

    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: root.isSvg ? svgIcon.bottom : glyphText.bottom
        anchors.topMargin: Math.round(root.barHeight * 0.14)
        width: parent.width - 16
        visible: root.hasDetail
        text: root.detail
        color: root.active ? Colors.on_primary : Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.26 * Settings.fontScale)
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation {
                duration: 150
            }
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        enabled: root.interactive

        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                root.secondaryActivated();
            else
                root.activated();
        }
    }
}
