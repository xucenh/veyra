import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import qs.services
import qs.components.Popups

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
    // from Settings (one source shared with IslandSurface, which seeds FROM
    // this rect), so the two can never drift.
    //
    // EXPANSION CONTRACT: the bar's `exclusiveZone` (Bar.qml) stays fixed at the
    // resting pill's bottom and is the ONLY thing that keeps windows out of the
    // top strip. The island surface lives in THIS PanelWindow and grows out of
    // this rect over windows — never grow the reservation with it. The bar
    // surface is full screen height in island mode so that growth never resizes
    // a mapped layer surface.
    readonly property bool island: Settings.dynamicIslandMode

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

    // ── notch (inverse top corners) ──────────────────────────────────────
    // When the pill is flush with the screen edge (top gap 0) its top edge
    // widens by `notchRadius` on each side and a concave fillet flows down into
    // the body — the "water drop" look where the bar seems poured onto the top
    // edge. This applies to the island (always floats, so it only happens when
    // its gap is 0) and to the normal bar whenever it is inset from the sides
    // and flush at the top. `notchProgress` eases 0 (plain rounded pill) <->
    // 1 (notched), so attaching to/detaching from the edge animates instead of
    // snapping. The fill is one closed path, so the top corners morph
    // continuously and a translucent fill is composited once. The border is the
    // same closed path in a clipped Shape, so its top edge can be removed
    // without splitting it into capped open strokes.
    readonly property real notchRadius: Radii.fixed(Math.round(root.barHeight * 0.64))
    readonly property bool notchActive: root.topInset <= 0 && root.radius > 0 && (root.island || root.sideInset > 0)
    property real notchProgress: 0
    // Stroke headroom around the path: it overhangs the body rect by
    // notchRadius, and a centered border stroke extends a few px more.
    readonly property real notchPad: root.notchRadius + 4

    // Geometry of the top-corner cubic. B = (0, cornerH) on the vertical side,
    // A = (cornerL, 0) on the top edge; its control points use a 0.5523*radius
    // offset to approximate a quarter circle, with the sign flipping so the
    // same cubic morphs convex (rounded pill) -> concave (fillet).
    readonly property real cornerH: root.radius - root.notchProgress * (root.radius - root.notchRadius)
    readonly property real cornerK: root.cornerH * 0.5523
    readonly property real cornerS: -1 + 2 * root.notchProgress
    readonly property real cornerL: root.radius - root.notchProgress * (root.radius + root.notchRadius)
    // Use the pill's ANIMATED width, not settledWidth: the width Behavior
    // eases the Item (and therefore its centered x) over 260 ms, while
    // settledWidth jumps to the target instantly. Reading the target here made
    // the drawn silhouette snap to the new width while x glided.
    readonly property real cornerR: pill.width - root.radius + root.notchProgress * (root.radius + root.notchRadius)

    // The border switches between two one-stroke paths at the very end of the
    // notch animation:
    //  - not attached: the closed path, top edge included, so a floating pill
    //    has a complete outline and no open-stroke caps at the top corners.
    //  - attached: the open perimeter WITHOUT the top edge, so no hairline runs
    //    across the screen edge, while both fillets still reach the top edge
    //    (their caps sit exactly at y=0; there is no clipped gap).
    // Only one path is drawn at a time, so their strokes can never overlap.
    readonly property bool notchAttached: root.notchProgress >= 0.999
    readonly property bool pillBorder: root.island || Settings.barFloating
        || root.notchActive

    Behavior on notchProgress {
        enabled: root.ready && Settings.animationsEnabled
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }
    onNotchActiveChanged: root.notchProgress = root.notchActive ? 1 : 0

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

    // Pill visibility. The island shell is drawn by the SAME surface, seeded
    // with this exact rect (`covered` = the shell is up). Both paint the same
    // translucent fill, so the pill's fill/border/shadow and resting content
    // step aside in the same frame the shell appears; the resting content's
    // opacity has a fade, so it dissolves into the island instead of popping.
    // `backgroundCovered` is kept as the fill/border/shadow switch (it is the
    // same value today, but it keeps the two concepts explicit for readers and
    // for future seeds).
    property bool covered: false
    property bool backgroundCovered: false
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
    //
    // A plain rounded-rect shadow is correct only while every corner is convex.
    // Once the pill attaches to the top edge (notchProgress > 0) its top
    // corners are concave fillets, which RectangularShadow cannot express — it
    // would keep a floating pill's rounded halo in the fillets. The shape path
    // shadow takes over for the whole notch morph; at progress 0 both
    // silhouettes are the ordinary rounded pill, so the handover is seamless.
    RectangularShadow {
        anchors {
            // Follows the pill (animated y), so the shadow does not snap when
            // the bar leaves/enters the top edge.
            top: pill.top
            left: pill.left
            right: pill.right
        }
        visible: Settings.shadowsEnabled && !root.backgroundCovered
            && root.notchProgress <= 0.001
        height: pill.height
        radius: root.radius
        blur: Settings.shadowSoftness
        spread: Settings.shadowSpread
        offset: Qt.vector2d(Settings.shadowOffsetX, Settings.shadowOffsetY)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    NotchShadow {
        anchors {
            top: pill.top
            left: pill.left
            right: pill.right
        }
        visible: Settings.shadowsEnabled && !root.backgroundCovered
            && root.notchProgress > 0.001
        height: pill.height
        radius: root.radius
        notchRadius: root.notchRadius
        notchProgress: root.notchProgress
        blur: Settings.shadowSoftness
        spread: Settings.shadowSpread
        offset: Qt.vector2d(Settings.shadowOffsetX, Settings.shadowOffsetY)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    // The pill outline. A Shape (not a Rectangle) because the top corners morph
    // between an ordinary round pill and the notch's concave fillet (see
    // notchProgress above). The fill is one closed path, never composited on top
    // of itself; the border is that path stroked once (closed), or the same perimeter
    // without the top edge when the notch is attached.
    Item {
        id: pill
        anchors.horizontalCenter: parent.horizontalCenter
        // Not an anchored margin: `y` is a plain property, so the floating top
        // gap can be eased (anchor margins are not animatable in practice).
        y: root.topInset
        width: root.settledWidth
        height: root.settledHeight
        // The island shell is seeded with this rect in the SAME surface (see
        // `covered`).
        opacity: root.backgroundCovered ? 0 : 1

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

        Shape {
            id: outline
            // The notch overhang lies OUTSIDE the body rect, and a centered
            // border stroke extends a couple px further: pad the shape so the
            // path is never cut at its own edges. The top stays unpadded (it is
            // the screen edge, where any stroke is off-screen anyway).
            anchors.fill: parent
            anchors.leftMargin: -root.notchPad
            anchors.rightMargin: -root.notchPad
            anchors.bottomMargin: -root.notchPad
            anchors.topMargin: 0
            // Native high-quality AA without a multisampled offscreen layer.
            preferredRendererType: Shape.CurveRenderer

            readonly property real ox: root.notchPad
            // The pill Item's width/height are the eased values (the Behaviors
            // live there); settledWidth/Height are the targets and jump.
            readonly property real w: Math.max(0.001, pill.width)
            readonly property real h: Math.max(0.001, pill.height)
            readonly property real r: Math.max(0.001, root.radius)

            // Fill only. The border is the same path stroked once below:
            // closed (top edge included) while floating, or the open perimeter
            // without the top edge when attached. One stroke, no caps at a
            // junction with a separate top-edge path, hence no cap stubs.
            ShapePath {
                fillColor: Settings.surface(Colors.surface)
                strokeWidth: 0

                startX: outline.ox + root.cornerL
                startY: 0
                PathLine {
                    x: outline.ox + root.cornerR
                    y: 0
                }
                // Top-right corner: same cubic in reverse; the control sign
                // flips with notchProgress (convex <-> concave).
                PathCubic {
                    x: outline.ox + outline.w
                    y: root.cornerH
                    control1X: outline.ox + root.cornerR - root.cornerS * root.cornerK
                    control1Y: 0
                    control2X: outline.ox + outline.w
                    control2Y: root.cornerH - root.cornerK
                }
                PathLine {
                    x: outline.ox + outline.w
                    y: outline.h - outline.r
                }
                PathArc {
                    x: outline.ox + outline.w - outline.r
                    y: outline.h
                    radiusX: outline.r
                    radiusY: outline.r
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: outline.ox + outline.r
                    y: outline.h
                }
                PathArc {
                    x: outline.ox
                    y: outline.h - outline.r
                    radiusX: outline.r
                    radiusY: outline.r
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: outline.ox
                    y: root.cornerH
                }
                PathCubic {
                    x: outline.ox + root.cornerL
                    y: 0
                    control1X: outline.ox
                    control1Y: root.cornerH - root.cornerK
                    control2X: outline.ox + root.cornerL + root.cornerS * root.cornerK
                    control2Y: 0
                }
            }
        }

        // Not attached (floating pill): one CLOSED stroke, top edge included.
        Shape {
            id: borderClosed
            anchors.fill: outline
            visible: root.pillBorder && Settings.barBorder > 0 && !root.notchAttached
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: "transparent"
                strokeColor: Settings.borderColor
                strokeWidth: Settings.barBorder
                joinStyle: ShapePath.RoundJoin
                capStyle: ShapePath.FlatCap

                startX: outline.ox + root.cornerL
                startY: 0
                PathLine {
                    x: outline.ox + root.cornerR
                    y: 0
                }
                PathCubic {
                    x: outline.ox + outline.w
                    y: root.cornerH
                    control1X: outline.ox + root.cornerR - root.cornerS * root.cornerK
                    control1Y: 0
                    control2X: outline.ox + outline.w
                    control2Y: root.cornerH - root.cornerK
                }
                PathLine {
                    x: outline.ox + outline.w
                    y: outline.h - outline.r
                }
                PathArc {
                    x: outline.ox + outline.w - outline.r
                    y: outline.h
                    radiusX: outline.r
                    radiusY: outline.r
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: outline.ox + outline.r
                    y: outline.h
                }
                PathArc {
                    x: outline.ox
                    y: outline.h - outline.r
                    radiusX: outline.r
                    radiusY: outline.r
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: outline.ox
                    y: root.cornerH
                }
                PathCubic {
                    x: outline.ox + root.cornerL
                    y: 0
                    control1X: outline.ox
                    control1Y: root.cornerH - root.cornerK
                    control2X: outline.ox + root.cornerL + root.cornerS * root.cornerK
                    control2Y: 0
                }
            }
        }

        // Attached: one OPEN perimeter stroke, no top edge. Its ends sit at
        // y=0, so the fillet borders touch the screen edge instead of stopping
        // short of it.
        Shape {
            id: borderOpen
            anchors.fill: outline
            visible: root.pillBorder && Settings.barBorder > 0 && root.notchAttached
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: "transparent"
                strokeColor: Settings.borderColor
                strokeWidth: Settings.barBorder
                joinStyle: ShapePath.RoundJoin
                capStyle: ShapePath.FlatCap

                startX: outline.ox + root.cornerR
                startY: 0
                PathCubic {
                    x: outline.ox + outline.w
                    y: root.cornerH
                    control1X: outline.ox + root.cornerR - root.cornerS * root.cornerK
                    control1Y: 0
                    control2X: outline.ox + outline.w
                    control2Y: root.cornerH - root.cornerK
                }
                PathLine {
                    x: outline.ox + outline.w
                    y: outline.h - outline.r
                }
                PathArc {
                    x: outline.ox + outline.w - outline.r
                    y: outline.h
                    radiusX: outline.r
                    radiusY: outline.r
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: outline.ox + outline.r
                    y: outline.h
                }
                PathArc {
                    x: outline.ox
                    y: outline.h - outline.r
                    radiusX: outline.r
                    radiusY: outline.r
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: outline.ox
                    y: root.cornerH
                }
                PathCubic {
                    x: outline.ox + root.cornerL
                    y: 0
                    control1X: outline.ox
                    control1Y: root.cornerH - root.cornerK
                    control2X: outline.ox + root.cornerL + root.cornerS * root.cornerK
                    control2Y: 0
                }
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
        visible: !root.backgroundCovered
        thickness: (root.island || Settings.barFloating || root.notchActive)
            ? 0 : Settings.barBorder
        color: Settings.borderColor
    }

    // Content overlays the pill exactly.
    Item {
        id: foreground
        anchors.fill: pill
    }

    // Startup: measure instantly (ready still false, so no ease), then arm
    // the animations. Every later driver change eases the pill. The notch is
    // seeded too: if the shell starts already flush (top gap 0), notchActive is
    // true from the first binding and its change handler never fires.
    Component.onCompleted: {
        root.refresh();
        root.notchProgress = root.notchActive ? 1 : 0;
        root.ready = true;
    }

    // Pill width = surface width minus the floating side insets, or the small
    // centered island while island mode is on. Only the pill changes; the
    // surface never resizes, so no layer-shell reconfigure is needed for a
    // floating/sticky/island switch.
    function refresh(): void {
        // Compute from panelWidth DIRECTLY, never from the derived `islandWidth`
        // property: both re-evaluate on a panelWidth change, but this signal
        // handler can run before that binding updates. At startup panelWidth
        // goes 0 -> screen width, so reading the stale binding computed
        // islandWidth(0) = 0 — a zero-width pill (no background, empty mask,
        // clock still painted) that nothing refreshed again.
        root.settledWidth = root.island ? Settings.islandWidth(root.panelWidth) : Math.max(0, root.panelWidth - 2 * root.sideInset);
        root.settledHeight = root.barHeight;
    }

    onPanelWidthChanged: root.refresh()
    onBarHeightChanged: root.refresh()
    onSideInsetChanged: root.refresh()
    onIslandChanged: root.refresh()
}
