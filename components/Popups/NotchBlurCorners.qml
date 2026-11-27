import QtQuick
import Quickshell

// The notched top edge of a surface as a blur-region fragment: the widened top
// strip with its two concave corner fillets carved out.
//
// ext-background-effect only takes rectangles and the fillet is concave, so no
// rectangle can follow it. A Region can be an Ellipse and can Subtract, and the
// fill draws each fillet as a 0.5523 quarter-circle approximation — "strip minus
// two quarter discs" is therefore the same silhouette to sub-pixel accuracy.
//
// The previous version covered each corner with one r x r square. That square
// also covers the area OUTSIDE the fillet, so with the bar/island flush against
// the screen edge (top gap 0) the backdrop blur showed as a hard-edged blurry
// rectangle sticking out beside each concave corner. Matches the shadow, which
// already follows the notch exactly (NotchShadow).
//
// Rounding is to the nearest pixel for every edge and both discs: a systematic
// inset here shows up as an unblurred rim along the fillets (the fill is
// translucent), while a sub-pixel rounding error either way is invisible.
Region {
    id: root

    // Absolute screen coordinates of the surface's top edge: the body (shell)
    // left edge, top edge and width, plus the overhang extents — BarPopup's
    // cornerL/cornerH for the bar pill, PopupBase's notch overhang for the
    // island shell.
    required property real bodyX
    required property real bodyY
    required property real bodyW
    required property real overhangW
    required property real overhangH

    // A notch only exists while the top edge is actually widened.
    readonly property bool notched: root.overhangW >= 1 && root.overhangH >= 1

    x: Math.round(root.bodyX - root.overhangW)
    y: Math.round(root.bodyY)
    width: root.notched
        ? Math.round(root.bodyX + root.bodyW + root.overhangW) - root.x : 0
    height: root.notched
        ? Math.round(root.bodyY + root.overhangH) - root.y : 0

    // Fillet discs. Each is centred on the strip's bottom edge, one overhang
    // width/height in from its corner, so exactly its quarter inside the strip
    // is the concave cut; the rest of the disc lies outside the strip and
    // subtracts nothing.
    Region {
        readonly property real rx: root.notched ? root.overhangW : 0
        readonly property real ry: root.notched ? root.overhangH : 0
        x: Math.round(root.bodyX - 2 * rx)
        y: Math.round(root.bodyY)
        width: Math.round(root.bodyX) - x
        height: Math.round(root.bodyY + 2 * ry) - y
        shape: RegionShape.Ellipse
        intersection: Intersection.Subtract
    }
    Region {
        readonly property real rx: root.notched ? root.overhangW : 0
        readonly property real ry: root.notched ? root.overhangH : 0
        x: Math.round(root.bodyX + root.bodyW)
        y: Math.round(root.bodyY)
        width: Math.round(root.bodyX + root.bodyW + 2 * rx) - x
        height: Math.round(root.bodyY + 2 * ry) - y
        shape: RegionShape.Ellipse
        intersection: Intersection.Subtract
    }
}
