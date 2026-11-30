import QtQuick
import qs.services
import qs.components.Networking

// Reusable thin control-center row tile: icon and one line of text, both
// left-aligned. Left click = toggle/cycle (primary action), right click =
// secondary action (e.g. network: open panel). Selected state uses the
// Material selection role (`primary` bg + `on_primary` content), idle uses a
// container fill with a state-layer hover tint.
//
// The text is the live `detail` when there is one (connected network/device
// name), otherwise the static `label`.
Rectangle {
    id: root

    required property int barHeight
    property string glyph: ""
    property string iconSource: ""
    property string label: ""
    readonly property bool isSvg: root.iconSource !== ""
    property string detail: ""
    property bool active: false
    property bool interactive: true

    signal activated
    signal secondaryActivated

    readonly property string text: root.detail !== "" ? root.detail : root.label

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
        anchors.left: parent.left
        anchors.leftMargin: Math.round(root.barHeight * 0.36)
        anchors.verticalCenter: parent.verticalCenter
        visible: root.isSvg
        width: Math.round(parent.height * 0.46 * Settings.iconScale)
        height: width
        path: root.iconSource
        tint: root.active ? Colors.on_primary : Colors.on_surface
    }

    Text {
        id: glyphText
        anchors.left: parent.left
        anchors.leftMargin: Math.round(root.barHeight * 0.36)
        anchors.verticalCenter: parent.verticalCenter
        visible: !root.isSvg
        text: root.glyph
        color: root.active ? Colors.on_primary : Colors.on_surface
        font.family: Fonts.icons
        font.pixelSize: Math.round(parent.height * 0.42 * Settings.fontScale)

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
        anchors.left: root.isSvg ? svgIcon.right : glyphText.right
        anchors.leftMargin: Math.round(root.barHeight * 0.24)
        anchors.right: parent.right
        anchors.rightMargin: Math.round(root.barHeight * 0.36)
        anchors.verticalCenter: parent.verticalCenter
        text: root.text
        color: root.active ? Colors.on_primary
            : root.detail !== "" ? Colors.on_surface_variant : Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
        elide: Text.ElideRight
        maximumLineCount: 1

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
