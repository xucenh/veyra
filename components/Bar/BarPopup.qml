import QtQuick
import QtQuick.Effects
import qs.services

// The bar pill: a plain Item hosted directly in the Bar PanelWindow (NOT a
// window of its own). The pill MUST live in a layer-shell surface: the scroll
// overview renders TOP/OVERLAY layer surfaces at full scale but skips
// xdg-popup children, so a PopupWindow pill vanished in the overview while
// toasts (PanelWindows) stayed. Drawing here keeps the bar visible there,
// while the panel's Top layer keeps it under fullscreen windows.
//
// The panel surface is a fixed full-screen width (forced by its own anchors),
// so the pill eases inside it via settledWidth/Height (PopupBase shell
// method): floating/sticky and bar-height changes grow/shrink symmetrically
// from the screen center instead of reconfiguring the layer surface. The pill
// sits at the content top (y = 0); its top shadow is clipped by the surface
// edge, which is harmless — the bar hugs the screen top, so that shadow is
// off-screen anyway. Bottom/side shadows keep their full frame.
Item {
    id: root

    default property alias content: foreground.data

    property int barHeight: 36
    // Floating = pill, sticky = square full-width bar.
    property real radius: Settings.barFloating ? root.barHeight / 2 : 0

    // Size drivers. The pill eases toward these (never snaps); the surface
    // stays fixed, so no layer-surface reconfigure ever happens mid-animation.
    property real panelWidth: 0
    property real settledWidth: 0
    property real settledHeight: 0
    // Flipped after the startup measure lands so the first frame is instant
    // (same role as PopupBase.isOpen gating its shell Behaviors).
    property bool ready: false

    // Transparent frame below/beside the pill for the drop shadow (blur 24 +
    // offset 10,12). No top frame: the pill sits at y = 0 (see above).
    property real elevationMargin: 40

    // Mapping base for PopupBase seat math: covers the pill, so x coordinates
    // measured here equal panel-local ones.
    readonly property alias contentBase: foreground

    // Drop shadow, smaller than every PopupBase panel: short under-glow, no
    // sideways cast. Narrower than the pill by shadowSideInset per side: the
    // pill spans the full surface width, so a full-width shadow's blur would
    // clip hard at the surface edge. Static here (the bar never
    // opens/closes), so no opacity/offset bindings.
    property real shadowSideInset: 18
    RectangularShadow {
        anchors {
            top: parent.top
            left: pill.left
            right: pill.right
            leftMargin: root.shadowSideInset
            rightMargin: root.shadowSideInset
        }
        visible: Settings.shadowsEnabled
        height: pill.height
        radius: root.radius
        blur: 14
        spread: 0
        offset: Qt.vector2d(0, 6)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    Rectangle {
        id: pill
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
        }
        width: root.settledWidth
        height: root.settledHeight
        color: Colors.surface
        radius: root.radius

        // Floating/sticky + bar-height changes ease the pill instead of
        // snapping (PopupBase shell method). Gated on `ready` so the startup
        // measure lands instantly.
        Behavior on width {
            enabled: root.ready && Settings.animationsEnabled
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }
        Behavior on height {
            enabled: root.ready && Settings.animationsEnabled
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        // Right-click on empty bar space opens the control center under the
        // cursor. The click x is pill-local (= panel-local at rest),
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

    // Content overlays the pill exactly.
    Item {
        id: foreground
        anchors.fill: pill
    }

    // Startup: measure instantly (ready still false, so no ease), then arm
    // the animations. Every later driver change eases the pill.
    Component.onCompleted: {
        root.settledWidth = root.panelWidth;
        root.settledHeight = root.barHeight;
        root.ready = true;
    }

    onPanelWidthChanged: root.settledWidth = root.panelWidth
    onBarHeightChanged: root.settledHeight = root.barHeight
}
