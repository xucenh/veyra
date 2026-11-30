import QtQuick
import qs.services

// Reusable labelled slider row: a trailing value and a full-width pill bar
// whose fill marks the position (no knob; press/drag anywhere on the bar).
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
    // Disabled rows dim and ignore drags (e.g. floating-only sliders while sticky).
    property bool enabled: true

    signal moved(real value)

    readonly property real fraction: root.to > root.from
        ? (root.value - root.from) / (root.to - root.from) : 0

    implicitHeight: header.implicitHeight + track.height + 10
    opacity: root.enabled ? 1 : 0.4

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
        // Flat bar: no knob, the filled pill itself shows the position.
        height: Math.round(root.barHeight * 0.22)
        radius: Radii.pill(height)
        color: Settings.innerSurface(Colors.surface_container_highest)

        Rectangle {
            id: fill
            // No knob: the filled pill is the position indicator, so it maps
            // straight to the fraction (clamped) and never overshoots.
            width: Math.round(parent.width
                * Math.max(0, Math.min(1, root.fraction)))
            height: parent.height
            radius: parent.radius
            color: Colors.primary
        }

        MouseArea {
            id: dragArea
            anchors.fill: parent
            // Grow the hit area vertically so the thin track is easy to grab.
            anchors.topMargin: -Math.round(root.barHeight * 0.18)
            anchors.bottomMargin: -Math.round(root.barHeight * 0.18)
            cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            enabled: root.enabled
            // Keep the drag once grabbed: without this, moving the pointer off
            // the track line (any vertical motion inside a Flickable, e.g. the
            // settings window) hands the grab to the Flickable and the slider
            // stops tracking mid-drag. (`keepMouseGrab` is a Flickable /
            // MultiPointTouchArea property — MouseArea only has preventStealing;
            // moves outside the area still arrive while pressed.)
            preventStealing: true

            function valueAt(mx) {
                // No knob: the press point maps straight onto the track.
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
