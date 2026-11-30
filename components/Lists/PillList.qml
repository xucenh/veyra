import QtQuick
import qs.services

// Vertical list with one shared moving selection pill (workspaces-indicator
// pattern). Rows carry no fill of their own; they flip text colour on
// `selected` while this pill glides behind them.
//
// Contract: every delegate is exactly `rowH` tall. `filtering` jumps the pill
// instantly instead of gliding (use while the model is being refiltered).
// `fittedHeight` is for panels that shrink to content; fixed-height callers
// (clipboard pane) ignore it and size the list themselves.
ListView {
    id: root

    property int rowH: Math.round(36 * 1.1)
    property bool filtering: false
    property real maxHeight: 0
    // Pointer hover, independent of the selection: the hovered row only gets a
    // lighter fill, it never moves `currentIndex`. -1 = no row hovered.
    property int hoverIndex: -1

    onCountChanged: root.hoverIndex = -1

    readonly property real fittedHeight: count === 0
        ? 0 : Math.min(count * rowH, maxHeight)

    spacing: 2
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    interactive: contentHeight > height
    onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

    // Fired when the view is scrolled to the bottom of real content.
    // Panels use it to page more rows in (clipboard 10-by-10). No handler = no-op.
    signal reachedEnd()
    onAtYEndChanged: {
        if (atYEnd && contentHeight > height)
            root.reachedEnd();
    }

    Rectangle {
        parent: root.contentItem
        width: root.width
        height: root.rowH
        y: Math.max(0, root.hoverIndex) * (root.rowH + root.spacing)
        radius: Radii.pill(height)
        color: Colors.surface_container_high
        visible: root.hoverIndex >= 0 && root.hoverIndex < root.count
            && root.hoverIndex !== root.currentIndex
        z: -2
    }

    Rectangle {
        parent: root.contentItem
        width: root.width
        height: root.rowH
        y: Math.max(0, root.currentIndex) * (root.rowH + root.spacing)
        radius: Radii.pill(height)
        color: Colors.primary
        visible: root.count > 0 && root.currentIndex >= 0
        z: -1

        Behavior on y {
            enabled: Settings.animationsEnabled && !root.filtering
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
    }
}
