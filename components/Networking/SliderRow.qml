import QtQuick
import qs.services

// Reusable labelled slider row: a trailing value, a fill track and a draggable
// knob. Fully rounded (pill track, circular knob) per the design rule.
Item {
    id: root

    required property int barHeight
    property string glyph: ""
    property string label: ""
    property string valueText: ""
    property real from: 0
    property real to: 1
    property real value: root.from
    property real stepSize: 0

    signal moved(real value)

    readonly property real fraction: root.to > root.from
        ? (root.value - root.from) / (root.to - root.from) : 0

    implicitHeight: header.implicitHeight + track.height + 10

    function snap(v) {
        let x = Math.max(root.from, Math.min(root.to, v));
        if (root.stepSize > 0)
            x = Math.round(x / root.stepSize) * root.stepSize;
        return x;
    }

    Row {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.glyph !== ""
            text: root.glyph
            color: Colors.on_surface
            font.family: Fonts.icons
            font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x
                - (valueLabel.visible ? valueLabel.width + 12 : 0)
            text: root.label
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
            elide: Text.ElideRight
        }

        Text {
            id: valueLabel
            anchors.verticalCenter: parent.verticalCenter
            visible: root.valueText !== ""
            text: root.valueText
            color: Colors.primary
            font.family: Fonts.fixed
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
            font.bold: true
        }
    }

    Rectangle {
        id: track
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: Math.round(root.barHeight * 0.28)
        radius: height / 2
        color: Colors.surface_container_highest

        Rectangle {
            width: parent.width * Math.max(0, Math.min(1, root.fraction))
            height: parent.height
            radius: parent.radius
            color: Colors.primary
        }

        Rectangle {
            id: knob
            width: Math.round(root.barHeight * 0.5)
            height: width
            radius: height / 2
            y: (parent.height - height) / 2
            x: knob.restX
            color: Colors.primary
            border.width: 0

            readonly property real restX: Math.round(
                (parent.width - width) * Math.max(0, Math.min(1, root.fraction)))

            Behavior on x {
                enabled: (!dragArea.pressed) && Settings.animationsEnabled
                NumberAnimation { duration: 80 }
            }
        }

        MouseArea {
            id: dragArea
            anchors.fill: parent
            // Grow the hit area vertically so the thin track is easy to grab.
            anchors.topMargin: -Math.round(root.barHeight * 0.18)
            anchors.bottomMargin: -Math.round(root.barHeight * 0.18)
            cursorShape: Qt.PointingHandCursor

            function valueAt(mx) {
                const f = Math.max(0, Math.min(1, mx / track.width));
                return root.snap(root.from + f * (root.to - root.from));
            }

            onPressed: mouse => root.moved(valueAt(mouse.x))
            onPositionChanged: mouse => {
                if (pressed)
                    root.moved(valueAt(mouse.x));
            }
        }
    }
}
