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
// sits at the content top (y = topInset); the TOP part of its symmetric shadow
// is clipped by the surface/screen edge, which is harmless — the bar hugs the
// screen top, so that shadow falls off-screen anyway. Left/right/bottom keep
// their full frame.
Item {
    id: root

    default property alias content: foreground.data

    property int barHeight: 36

    // Island mode: a small pill floating at the top center, far narrower than
    // the screen. Sits on a top gap even when the bar is sticky, so it reads as
    // a floating island rather than a shrunken full-width bar. Geometry comes
    // from Settings (one source shared with IslandHost, which opens FROM this
    // rect), so the two can never drift.
    //
    // EXPANSION CONTRACT: the bar's `exclusiveZone` (Bar.qml) stays fixed at the
    // resting pill's bottom and is the ONLY thing that keeps windows out of the
    // top strip. A panel opening inside the island is hosted by IslandHost, a
    // separate Overlay-layer surface that grows out of this rect and draws over
    // windows — never grow the reservation with it. Vertical headroom is bounded
    // by the bar surface's fixed `implicitHeight`; raise that constant (never
    // resize on toggle) if the island itself ever expands downward.
    readonly property bool island: Settings.dynamicIslandMode
    readonly property real islandWidth: Settings.islandWidth(root.panelWidth)

    // Round when floating, or when sticky but still inset from the screen edges
    // (then the side hairline needs its corner arcs). Sticky + zero side inset
    // is a full-width bar flush to the edge: nothing left to round, so the
    // pill goes square. `sideInset` is declared below; the binding stays
    // reactive to it. Island mode keeps the pill fully round and off the top
    // edge regardless of the floating/sticky settings, so it always reads as a
    // floating island.
    property real radius: (root.island || Settings.barFloating || Settings.barSideMargin > 0) ? Radii.pill(root.barHeight) : 0

    // Floating geometry lives HERE, inside the (always full-width, top-flush)
    // bar surface — never in layer-shell margins, which are not reliably
    // re-applied to a mapped surface (see Bar.qml). The side inset applies to
    // BOTH states; only the top gap is floating-only (and always on for the
    // island, which floats by definition).
    readonly property real sideInset: Settings.barSideMargin
    readonly property real topInset: (root.island || Settings.barFloating) ? Settings.barTopGap : 0

    // Eased so the corners round/unround during a floating <-> sticky switch
    // (pill and shadow both read this value).
    Behavior on radius {
        enabled: root.ready && Settings.animationsEnabled
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }

    // Size drivers. The pill eases toward these (never snaps); the surface
    // stays fixed, so no layer-surface reconfigure ever happens mid-animation.
    property real panelWidth: 0
    property real settledWidth: 0
    property real settledHeight: 0
    // Flipped after the startup measure lands so the first frame is instant
    // (same role as PopupBase.isOpen gating its shell Behaviors).
    property bool ready: false

    // Transparent frame around the pill for the drop shadow. The tuning
    // (softness + spread + offset) is capped so it fits this frame. The top
    // slice is clipped by the surface edge; left/right/bottom have the full
    // frame.
    property real elevationMargin: 40

    // Pill visibility. The island host draws a panel over this exact rect while
    // it is on screen (`covered`), and both surfaces paint the same translucent
    // color — compositing them twice would darken the island. The Bar hides the
    // pill (and its blur) for that window.
    property bool covered: false
    // Mapping base for PopupBase seat math: covers the pill, so x coordinates
    // measured here equal panel-local ones.
    readonly property alias contentBase: foreground
    // The pill itself, for the bar's ext-background-effect blur region (its
    // y/width/height animate, so the Region follows the pill).
    readonly property alias blurItem: pill

    // Drop shadow, smaller than every PopupBase panel: the shared
    // softness/spread/offset from Settings. Full pill width: the floating side
    // inset keeps the blur inside the surface; a sticky, full-width pill clips
    // it at the screen edge, where it is invisible anyway. Static here (the bar
    // never opens/closes), so no opacity/transform bindings.
    RectangularShadow {
        anchors {
            // Follows the pill (animated y), so the shadow does not snap when
            // the bar leaves/enters the top edge.
            top: pill.top
            left: pill.left
            right: pill.right
        }
        visible: Settings.shadowsEnabled && !root.covered
        height: pill.height
        radius: root.radius
        blur: Settings.shadowSoftness
        spread: Settings.shadowSpread
        offset: Qt.vector2d(Settings.shadowOffsetX, Settings.shadowOffsetY)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    Rectangle {
        id: pill
        anchors.horizontalCenter: parent.horizontalCenter
        // Not an anchored margin: `y` is a plain property, so the floating top
        // gap can be eased (anchor margins are not animatable in practice).
        y: root.topInset
        width: root.settledWidth
        height: root.settledHeight
        color: Settings.surface(Colors.surface)
        radius: root.radius
        // The island host draws the panel over this rect (see `covered`).
        opacity: root.covered ? 0 : 1
        // Floating (and the island, which always floats) gets the all-round
        // Rectangle border; sticky is drawn by BarBorder below (bottom edge +
        // sides only, never across the top).
        border.width: (root.island || Settings.barFloating) ? Settings.barBorder : 0
        border.color: Settings.borderColor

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
        // Top gap (floating) <-> flush (sticky): the vertical half of the
        // switch, matching the width ease above.
        Behavior on y {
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
            // The pill is invisible while an island panel covers it; never let
            // clicks through to the control center from behind that panel.
            enabled: !root.covered
            onClicked: mouse => {
                if (Panels.current === "controlcenter")
                    Panels.toggle("controlcenter");
                else
                    Panels.toggleAt("controlcenter", mouse.x);
            }
        }
    }

    // Sticky border: bottom edge + both bottom corner arcs, plus the straight
    // sides when the bar is inset from the screen edges. Floating keeps the
    // pill's own all-round border above.
    BarBorder {
        anchors.fill: pill
        radius: root.radius
        visible: !root.covered
        thickness: (root.island || Settings.barFloating) ? 0 : Settings.barBorder
        color: Settings.borderColor
        sides: root.sideInset > 0
    }

    // Content overlays the pill exactly.
    Item {
        id: foreground
        anchors.fill: pill
    }

    // Startup: measure instantly (ready still false, so no ease), then arm
    // the animations. Every later driver change eases the pill.
    Component.onCompleted: {
        root.refresh();
        root.ready = true;
    }

    // Pill width = surface width minus the floating side insets, or the small
    // centered island while island mode is on. Only the pill changes; the
    // surface never resizes, so no layer-shell reconfigure is needed for a
    // floating/sticky/island switch.
    function refresh(): void {
        root.settledWidth = root.island
            ? root.islandWidth
            : Math.max(0, root.panelWidth - 2 * root.sideInset);
        root.settledHeight = root.barHeight;
    }

    onPanelWidthChanged: root.refresh()
    onBarHeightChanged: root.refresh()
    onSideInsetChanged: root.refresh()
    onIslandChanged: root.refresh()
}
