import QtQuick
import qs.services

// String-options dropdown for the display panel (resolution / refresh).
// Same look as SecurityPicker, but options are plain strings.
Item {
    id: root

    required property int barHeight
    property string label: ""
    property var options: []
    property string value: ""

    signal picked(string value)

    property bool open: false

    readonly property int labelHeight: Math.round(barHeight * 0.5)
    readonly property int boxHeight: Math.round(barHeight * 0.86)

    implicitHeight: labelHeight + boxHeight
    implicitWidth: 220

    z: root.open ? 100 : 0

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
            anchors.right: parent.right
            anchors.leftMargin: 12
            anchors.rightMargin: 32
            text: root.value
            color: Colors.on_surface
            font.family: Fonts.fixed
            font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
            elide: Text.ElideRight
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

    // Opens UPWARD over the canvas; fixed to max 5 rows with scroll.
    // Never changes panel height: it floats above earlier content.
    Rectangle {
        id: dropdown
        visible: root.open
        z: 10
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: box.top
        anchors.bottomMargin: 4
        height: Math.min(5, root.options.length) * rowH + 8
        radius: 10
        color: Colors.surface_container_highest
        border.width: 1
        border.color: Colors.outline_variant

        readonly property int rowH: Math.round(root.barHeight * 0.78)

        ListView {
            id: listView
            anchors.fill: parent
            anchors.margins: 4
            clip: true
            model: root.options
            delegate: Rectangle {
                required property var modelData
                required property int index
                width: listView.width
                height: dropdown.rowH
                radius: height / 2
                color: (itemHover.containsMouse || modelData === root.value)
                    ? Colors.surface_container_high : "transparent"

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    text: modelData
                    color: modelData === root.value ? Colors.primary : Colors.on_surface
                    font.family: Fonts.fixed
                    font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
                }

                MouseArea {
                    id: itemHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.picked(modelData);
                        root.open = false;
                    }
                }
            }
        }
    }
}
