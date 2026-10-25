import QtQuick
import qs.services

// Indeterminate spinner shown in place of an action glyph while an async op
// (scan / pair / connect) is in flight. Mirrors IconButton's box size so it can
// swap in for one without changing layout. Tinted by the caller. Non-interactive
// by default (it is a busy indicator); set `interactive: true` to re-enable the
// click/`activated` signal (used to cancel an in-flight op).
Item {
    id: root

    required property int barHeight
    property color tint: Colors.on_surface_variant
    property real sizeFactor: 1.0
    property bool interactive: false

    // Exposed so a parent row keeps its hover state layer over this spinner
    // too (see ActionButton.hovered).
    readonly property bool hovered: hover.containsMouse

    signal activated

    implicitWidth: Math.round(barHeight * 0.7 * sizeFactor)
    implicitHeight: implicitWidth

    Text {
        anchors.centerIn: parent
        text: "\u{f0450}"
        color: root.tint
        font.family: Fonts.icons
        font.pixelSize: Math.round(root.barHeight * 0.38 * root.sizeFactor * Settings.fontScale)

        RotationAnimator on rotation {
            from: 0
            to: 360
            duration: 900
            loops: Animation.Infinite
            running: root.visible && Settings.animationsEnabled
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        enabled: root.interactive
        cursorShape: root.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.activated()
    }
}
