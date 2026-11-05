import QtQuick
import qs.services

Rectangle {
    id: root

    required property int barHeight
    property string glyph: ""
    property string iconSource: ""
    readonly property bool isSvg: root.iconSource !== ""
    property color tint: Colors.on_surface_variant
    // Hover state layer. Overridable so a button sitting on a coloured row (e.g.
    // the connected-network row) can tint with on_primary instead of a grey
    // container fill that would swallow its glyph.
    property color hoverColor: Settings.innerSurface(Colors.surface_container_highest)
    // Resting fill for a toggle-style button (e.g. `primary` while selected).
    property color baseColor: "transparent"
    property real sizeFactor: 1.0

    // Exposed so a parent row can keep its own hover state layer while the
    // pointer is over one of its buttons (overlapping MouseAreas: the button
    // takes hover delivery, the row's own containsMouse goes false).
    readonly property bool hovered: hover.containsMouse

    signal activated

    implicitWidth: Math.round(barHeight * 0.7 * sizeFactor)
    implicitHeight: Math.round(barHeight * 0.7 * sizeFactor)
    radius: Radii.pill(height)
    opacity: enabled ? 1 : 0.4
    color: hover.containsMouse ? root.hoverColor : root.baseColor

    Text {
        anchors.centerIn: parent
        visible: !root.isSvg
        text: root.glyph
        color: root.tint
        font.family: Fonts.icons
        font.pixelSize: Math.round(root.barHeight * 0.38 * root.sizeFactor * Settings.fontScale)
    }

    TintedIcon {
        anchors.centerIn: parent
        visible: root.isSvg
        width: Math.round(root.barHeight * 0.5 * root.sizeFactor * Settings.iconScale)
        height: width
        path: root.iconSource
        tint: root.tint
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        enabled: root.enabled
        onClicked: root.activated()
    }
}
