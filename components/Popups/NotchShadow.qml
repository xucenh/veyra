pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// Shape-accurate drop shadow for the notched bar pill and the island shell.
//
// WHY this exists: RectangularShadow can only round corners CONVEXLY. Once the
// pill attaches to the screen's top edge (top gap 0) its two top corners are
// replaced by CONCAVE fillets (the "notch"), so a RectangularShadow behind it
// keeps drawing a floating pill's rounded top corners: its halo fills the
// fillets and it misses the overhang. This draws the exact same outline path
// the pill/shell fills (same cubic, same 0.5523 quarter-circle approximation,
// same notchProgress morph) and blurs it, so the shadow's shape equals the
// body's shape at every notchProgress.
//
// GEOMETRY: this item covers the BODY rect — exactly the rect a
// RectangularShadow is given. The notch overhang, the spread and the blur reach
// are drawn outside it, which QML items do not clip.
//
// The silhouette lives in a LAYER and MultiEffect is its layer.effect. That
// keeps source and effect on one item (no ShaderEffectSource source-rect
// mapping), so the halo, the `offset` and the body line up by construction —
// the same reason a layer effect cannot leave its own rect is why the padding
// below must cover the whole reach.
Item {
    id: root

    // Pill corner radius (bottom corners, and the top corners before the notch
    // is formed). Clamped to half the smaller side like a Rectangle radius.
    property real radius: 0
    // Notch overhang/concave fillet radius and its attachment 0 (rounded pill
    // floating) <-> 1 (fillet poured onto the screen edge).
    property real notchRadius: 0
    property real notchProgress: 0

    property real blur: 0
    property real spread: 0
    property vector2d offset: Qt.vector2d(0, 0)
    // Alpha is the shadow opacity: the silhouette is drawn opaque and the
    // effect applies this alpha once (see below).
    property color color: Qt.rgba(0, 0, 0, 0.4)

    readonly property real r: Math.max(0.001,
        Math.min(root.radius, root.width / 2, root.height / 2))
    // Top-corner cubic: B = (0, cornerH) on the vertical side, A = (cornerL, 0)
    // on the top edge; 0.5523 = quarter-circle control-point offset. The sign
    // (cornerS) flips so the same cubic morphs convex <-> concave.
    readonly property real cornerH: root.r - root.notchProgress * (root.r - root.notchRadius)
    readonly property real cornerK: root.cornerH * 0.5523
    readonly property real cornerS: -1 + 2 * root.notchProgress
    readonly property real cornerL: root.r - root.notchProgress * (root.r + root.notchRadius)
    readonly property real cornerR: root.width - root.r + root.notchProgress * (root.r + root.notchRadius)

    readonly property real strokeSpread: Math.max(0, root.spread)
    // Calibrated against RectangularShadow: its smoothstep² profile puts
    // roughly twice as much visible halo at the same nominal blur as this
    // gaussian does, so a 1:1 mapping made the notched shadow look harder than
    // every other popup's.
    readonly property int blurRadius: Math.max(2, Math.round(root.blur * 2))

    // Everything the shadow draws must fit INSIDE the layered item: the blur
    // reach, the spread stroke, the notch overhang and the offset. A layer
    // cannot draw outside its own rect.
    readonly property real padX: Math.ceil(root.notchRadius + root.strokeSpread
        + root.blurRadius + Math.abs(root.offset.x) + 2)
    readonly property real padY: Math.ceil(root.strokeSpread
        + root.blurRadius + Math.abs(root.offset.y) + 2)

    // The silhouette + its blur. The body rect maps onto this item's
    // (padX, padY) corner, shifted by the shadow offset, so the caller's
    // anchors are the pill's own rect.
    Item {
        id: layerItem
        x: -root.padX + root.offset.x
        y: -root.padY + root.offset.y
        width: root.width + 2 * root.padX
        height: root.height + 2 * root.padY
        // One alpha application for the whole shadow. The silhouette itself is
        // drawn OPAQUE: painting it translucent would composite the spread
        // stroke on top of the fill (two passes of the same colour) and leave a
        // darker contour line around the shape instead of a smooth shadow.
        opacity: root.color.a
        layer.enabled: true
        layer.smooth: true
        layer.effect: MultiEffect {
            blurEnabled: root.blur > 0
            blurMax: root.blurRadius
            blur: 1.0
            // The layer cannot grow, and auto padding would shift the source
            // rect; the padding above already contains the full blur reach.
            autoPaddingEnabled: false
        }

        Shape {
            x: root.padX
            y: root.padY
            width: root.width
            height: root.height
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                id: path

                readonly property color solidColor:
                    Qt.rgba(root.color.r, root.color.g, root.color.b, 1)
                fillColor: path.solidColor
                // Fill + the same-colour stroke = the fill grown by `spread` on
                // every side (two strokes on the path): the CSS spread rule
                // without expanding the path itself.
                strokeColor: path.solidColor
                strokeWidth: 2 * root.strokeSpread
                joinStyle: ShapePath.RoundJoin
                capStyle: ShapePath.FlatCap

                readonly property real ox: 0
                readonly property real w: Math.max(0.001, root.width)
                readonly property real h: Math.max(0.001, root.height)

                startX: path.ox + root.cornerL
                startY: 0
                PathLine {
                    x: path.ox + root.cornerR
                    y: 0
                }
                // Top-right corner: the same cubic as the pill's fill path.
                PathCubic {
                    x: path.ox + path.w
                    y: root.cornerH
                    control1X: path.ox + root.cornerR - root.cornerS * root.cornerK
                    control1Y: 0
                    control2X: path.ox + path.w
                    control2Y: root.cornerH - root.cornerK
                }
                PathLine {
                    x: path.ox + path.w
                    y: path.h - root.r
                }
                PathArc {
                    x: path.ox + path.w - root.r
                    y: path.h
                    radiusX: root.r
                    radiusY: root.r
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: path.ox + root.r
                    y: path.h
                }
                PathArc {
                    x: path.ox
                    y: path.h - root.r
                    radiusX: root.r
                    radiusY: root.r
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: path.ox
                    y: root.cornerH
                }
                PathCubic {
                    x: path.ox + root.cornerL
                    y: 0
                    control1X: path.ox
                    control1Y: root.cornerH - root.cornerK
                    control2X: path.ox + root.cornerL + root.cornerS * root.cornerK
                    control2Y: 0
                }
            }
        }
    }
}
