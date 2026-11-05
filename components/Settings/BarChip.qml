import QtQuick
import qs.services

// One draggable widget chip in the bar layout editor. Leaf component: it knows
// nothing about zones, it just reports "drag started / dropped here / right
// clicked here" in EDITOR coordinates, and BarEditor decides what that means.
Rectangle {
    id: root

    property string kind: ""
    // Untyped on purpose: BarEditor (the only user) exposes `dragging`.
    property var editor: null
    // Drag preview item, parented to the editor so it can float over the boxes.
    property Item ghost: null

    signal dragStarted(string kind, real w, real h, real x, real y)
    signal dragMoved(string kind, real x, real y)
    signal dragEnded(string kind, real x, real y)
    signal menuRequested(string kind, real x, real y)

    height: Math.round(Settings.barHeight * 1.1)
    radius: Radii.pill(height)
    color: mouse.containsMouse ? Settings.innerSurface(Colors.surface_container_highest) : Settings.innerSurface(Colors.surface_container_high)
    opacity: root.editor && root.editor.dragging === root.kind ? 0.35 : 1

    Behavior on color {
        enabled: Settings.animationsEnabled
        ColorAnimation { duration: 120 }
    }

    Text {
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        text: BarWidgets.nameOf(root.kind)
        color: Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(Settings.barHeight * 0.34 * Settings.fontScale)
        elide: Text.ElideRight
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        preventStealing: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        drag.target: root.ghost
        drag.axis: Drag.XAndYAxis

        // A press that never moves is a click, not a drop (drag.active is
        // already false again by the time onReleased runs).
        property point pressPos: Qt.point(0, 0)

        onPressed: (event) => {
            // Only the left button drags; right-click is the context menu.
            mouse.pressPos = Qt.point(event.x, event.y);
            mouse.drag.target = event.button === Qt.LeftButton ? root.ghost : null;
            if (event.button === Qt.LeftButton) {
                const p = mouse.mapToItem(root.editor, event.x, event.y);
                root.dragStarted(root.kind, root.width, root.height, p.x, p.y);
            }
        }
        onPositionChanged: (event) => {
            if (!root.editor || root.editor.dragging !== root.kind)
                return;
            const p = mouse.mapToItem(root.editor, event.x, event.y);
            root.dragMoved(root.kind, p.x, p.y);
        }
        onReleased: (event) => {
            // A plain click (no pointer travel) must not reorder anything.
            const travel = Math.abs(event.x - mouse.pressPos.x)
                + Math.abs(event.y - mouse.pressPos.y);
            if (travel < 6) {
                root.dragEnded(root.kind, -1, -1);
                return;
            }
            const p = mouse.mapToItem(root.editor, event.x, event.y);
            root.dragEnded(root.kind, p.x, p.y);
        }
        onCanceled: root.dragEnded(root.kind, -1, -1)
        onClicked: (event) => {
            if (event.button !== Qt.RightButton)
                return;
            const p = mouse.mapToItem(root.editor, event.x, event.y);
            root.menuRequested(root.kind, p.x, p.y);
        }
    }
}
