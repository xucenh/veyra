import QtQuick
import QtQuick.Shapes

// The shell outline shared by PopupBase panels and the dynamic island surface.
//
// One continuous fill path draws the body: an ordinary rounded rect at
// `notchProgress` 0, morphing its two TOP corners into the concave fillets of
// the notched island at progress 1. The fill is one CLOSED path, so it is
// composited exactly once. The border is that same path stroked once while
// floating (top edge included, corners are joins — not the caps of separate
// open strokes), and the same perimeter WITHOUT the top edge when attached.
//
// The border switches between two one-stroke paths at the end of the notch
// animation:
//  - not attached: closed, top edge included, so a floating shell has a
//    complete outline with no open-stroke caps.
//  - attached: open perimeter WITHOUT the top edge, so no hairline runs across
//    the screen edge, while both fillets still reach the top edge (their caps
//    sit at y=0; there is no clipped gap).
// Only one is drawn at a time, so their strokes can never overlap.
//
// Geometry is the same one BarPopup's pill uses: the body starts `pad` in from
// the left/right and at the very top of this item, with the notch overhang and
// centred-stroke headroom drawn OUTSIDE the body rect. A parent anchors the
// item's top to the body's top and its horizontal centre to the body's centre;
// `bodyWidth`/`bodyHeight` are the animated shell size.
Shape {
    id: root

    property real bodyWidth: 0
    property real bodyHeight: 0
    property real radius: 0
    property real notchRadius: 0
    property real notchProgress: 0

    property color fillColor: "transparent"
    property color borderColor: "transparent"
    property real borderWidth: 0

    // Notch overhang + centred-stroke headroom on the left/right and below.
    // The top is the attach edge and stays unpadded.
    readonly property real pad: Math.max(0, root.notchRadius) + 4
    width: Math.max(0.001, root.bodyWidth) + 2 * root.pad
    height: Math.max(0.001, root.bodyHeight) + root.pad
    preferredRendererType: Shape.CurveRenderer

    readonly property real ox: root.pad
    readonly property real w: Math.max(0.001, root.bodyWidth)
    readonly property real h: Math.max(0.001, root.bodyHeight)
    // Mirror Rectangle's radius clamp so a short/narrow panel cannot turn its
    // bottom corners inside out.
    readonly property real r: Math.max(0.001,
        Math.min(root.radius, root.bodyWidth / 2, root.bodyHeight / 2))
    // Top-corner cubic. B = (0, cornerH) on the vertical side, A = (cornerL, 0)
    // on the top edge; the control points use a 0.5523*radius offset to
    // approximate a quarter circle, with the sign flipping so the same cubic
    // morphs convex (rounded pill) <-> concave (fillet).
    readonly property real cornerH: root.r
        - root.notchProgress * (root.r - root.notchRadius)
    readonly property real cornerK: root.cornerH * 0.5523
    readonly property real cornerS: -1 + 2 * root.notchProgress
    readonly property real cornerL: root.r
        - root.notchProgress * (root.r + root.notchRadius)
    readonly property real cornerR: root.w - root.r
        + root.notchProgress * (root.r + root.notchRadius)

    // True only when the notch is fully attached; see the two border paths.
    readonly property bool notchAttached: root.notchProgress >= 0.999

    // Fill only; borders are stroked by the two Shapes below.
    ShapePath {
        fillColor: root.fillColor
        strokeWidth: 0

        startX: root.ox + root.cornerL
        startY: 0
        PathLine {
            x: root.ox + root.cornerR
            y: 0
        }
        // Top-right corner: same cubic in reverse; the control sign flips with
        // notchProgress (convex <-> concave).
        PathCubic {
            x: root.ox + root.w
            y: root.cornerH
            control1X: root.ox + root.cornerR - root.cornerS * root.cornerK
            control1Y: 0
            control2X: root.ox + root.w
            control2Y: root.cornerH - root.cornerK
        }
        PathLine {
            x: root.ox + root.w
            y: root.h - root.r
        }
        PathArc {
            x: root.ox + root.w - root.r
            y: root.h
            radiusX: root.r
            radiusY: root.r
            direction: PathArc.Clockwise
        }
        PathLine {
            x: root.ox + root.r
            y: root.h
        }
        PathArc {
            x: root.ox
            y: root.h - root.r
            radiusX: root.r
            radiusY: root.r
            direction: PathArc.Clockwise
        }
        PathLine {
            x: root.ox
            y: root.cornerH
        }
        PathCubic {
            x: root.ox + root.cornerL
            y: 0
            control1X: root.ox
            control1Y: root.cornerH - root.cornerK
            control2X: root.ox + root.cornerL + root.cornerS * root.cornerK
            control2Y: 0
        }
    }

    // Not attached: closed path, top edge included.
    Shape {
        id: borderClosed
        anchors.fill: parent
        visible: root.borderWidth > 0 && !root.notchAttached
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.borderColor
            strokeWidth: root.borderWidth
            joinStyle: ShapePath.RoundJoin
            capStyle: ShapePath.FlatCap

            startX: root.ox + root.cornerL
            startY: 0
            PathLine {
                x: root.ox + root.cornerR
                y: 0
            }
            PathCubic {
                x: root.ox + root.w
                y: root.cornerH
                control1X: root.ox + root.cornerR - root.cornerS * root.cornerK
                control1Y: 0
                control2X: root.ox + root.w
                control2Y: root.cornerH - root.cornerK
            }
            PathLine {
                x: root.ox + root.w
                y: root.h - root.r
            }
            PathArc {
                x: root.ox + root.w - root.r
                y: root.h
                radiusX: root.r
                radiusY: root.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: root.ox + root.r
                y: root.h
            }
            PathArc {
                x: root.ox
                y: root.h - root.r
                radiusX: root.r
                radiusY: root.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: root.ox
                y: root.cornerH
            }
            PathCubic {
                x: root.ox + root.cornerL
                y: 0
                control1X: root.ox
                control1Y: root.cornerH - root.cornerK
                control2X: root.ox + root.cornerL + root.cornerS * root.cornerK
                control2Y: 0
            }
        }
    }

    // Attached: open perimeter, no top edge. Its ends sit at y=0 so the
    // fillet borders touch the screen edge.
    Shape {
        id: borderOpen
        anchors.fill: parent
        visible: root.borderWidth > 0 && root.notchAttached
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.borderColor
            strokeWidth: root.borderWidth
            joinStyle: ShapePath.RoundJoin
            capStyle: ShapePath.FlatCap

            startX: root.ox + root.cornerR
            startY: 0
            PathCubic {
                x: root.ox + root.w
                y: root.cornerH
                control1X: root.ox + root.cornerR - root.cornerS * root.cornerK
                control1Y: 0
                control2X: root.ox + root.w
                control2Y: root.cornerH - root.cornerK
            }
            PathLine {
                x: root.ox + root.w
                y: root.h - root.r
            }
            PathArc {
                x: root.ox + root.w - root.r
                y: root.h
                radiusX: root.r
                radiusY: root.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: root.ox + root.r
                y: root.h
            }
            PathArc {
                x: root.ox
                y: root.h - root.r
                radiusX: root.r
                radiusY: root.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: root.ox
                y: root.cornerH
            }
            PathCubic {
                x: root.ox + root.cornerL
                y: 0
                control1X: root.ox
                control1Y: root.cornerH - root.cornerK
                control2X: root.ox + root.cornerL + root.cornerS * root.cornerK
                control2Y: 0
            }
        }
    }
}
