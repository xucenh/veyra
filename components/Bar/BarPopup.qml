import QtQuick
import Quickshell
import QtQuick.Effects
import qs.services

// The bar itself: a unique raw PopupWindow (NOT PopupBase) that draws the bar
// pill (with the shared drop-shadow look) and hosts the bar content. The
// PanelWindow (Bar) stays the anchor + exclusiveZone reserve and the parent
// of every popup. The surface carries a transparent `elevationMargin` frame
// around the pill (same pattern as PopupBase); the pill itself covers the
// panel exactly, so pill-local coordinates equal panel-local ones and
// PopupBase's seat math keeps working with anchorContentItem set to
// `contentBase`. Always visible: no open/close, no focus grab — simple.
PopupWindow {
    id: root

    default property alias content: foreground.data

    property var anchorWindow: null
    property int barHeight: 36
    // Floating = pill, sticky = square full-width bar.
    property real radius: Settings.barFloating ? root.barHeight / 2 : 0

    // Transparent frame between the pill and the surface edge. The drop
    // shadow (blur 24 + offset 10,12) lives here, and the rounded pill never
    // touches the surface boundary. `mask` keeps the frame click-through.
    property real elevationMargin: 40

    // Mapping base for PopupBase seat math: covers the panel exactly, so
    // coordinates measured here equal panel-local ones.
    readonly property alias contentBase: foreground

    anchor.window: root.anchorWindow
    anchor.edges: Edges.Top
    anchor.gravity: Edges.Bottom
    anchor.adjustment: PopupAdjustment.None
    anchor.rect.x: Math.round((root.anchorWindow ? root.anchorWindow.width : 0) / 2)
    anchor.rect.y: -root.elevationMargin

    width: (root.anchorWindow ? root.anchorWindow.width : 0) + root.elevationMargin * 2
    height: root.barHeight + root.elevationMargin * 2

    visible: true
    color: "transparent"

    // Limit input to the pill so the transparent frame is click-through.
    mask: Region {
        item: pill
    }

    // Drop shadow, same look as every PopupBase panel: light from the
    // top-left, cast toward the bottom-right. Static here (the bar never
    // opens/closes), so no opacity/offset bindings.
    RectangularShadow {
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.elevationMargin
        }
        visible: Settings.shadowsEnabled
        width: pill.width
        height: pill.height
        radius: root.radius
        blur: 24
        spread: 0
        offset: Qt.vector2d(10, 12)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    Rectangle {
        id: pill
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.elevationMargin
        }
        width: root.anchorWindow ? root.anchorWindow.width : 0
        height: root.barHeight
        color: Colors.surface
        radius: root.radius

        // Right-click on empty bar space opens the control center under the
        // cursor. The click x is pill-local (= panel-local, exact cover),
        // matching PopupBase.openAt(x); IPC toggles still land bar-centered.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onClicked: mouse => {
                if (Panels.current === "controlcenter")
                    Panels.toggle("controlcenter");
                else
                    Panels.toggleAt("controlcenter", mouse.x);
            }
        }
    }

    // Content overlays the pill exactly (NOT the full surface).
    Item {
        id: foreground
        anchors.fill: pill
    }
}
