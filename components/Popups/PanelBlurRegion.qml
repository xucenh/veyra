import QtQuick
import Quickshell

// Background-blur region for a shell (PopupBase panel or the dynamic island).
//
// The region is the shell's own rect grown by ONE pixel, with the radius grown
// by the same amount so the corner arcs stay concentric. The shell fill is
// translucent, so any part of it the blur does not reach shows the raw backdrop
// through it: a 1 px unblurred rim along every edge and a crescent at each
// rounded corner. Region rasterizes its rounded rect INWARD (pixel centres
// inside the shape), so even an exact rect leaves that rim. One pixel outward
// removes it; the extra blur lands on the wallpaper outside the shell, where
// blurred-vs-sharp is invisible.
//
// Notch mode gets the widened top strip with each concave fillet subtracted
// (see NotchBlurCorners), so the blur follows the drawn silhouette exactly
// instead of sticking out beside the corners as two blurred squares. Child
// Regions take ABSOLUTE window coordinates, which is why bodyX/bodyY are the
// shell's own top-left, not this Region's inset x/y.
Region {
    id: root

    // Shell rect in WINDOW coordinates, plus the shape driving it. All four
    // follow the animated shell (Behaviors on width/height/radius), so the
    // region rebuilds on every frame of an open/close/resize.
    property real bodyX: 0
    property real bodyY: 0
    property real bodyWidth: 0
    property real bodyHeight: 0
    property real shellRadius: 0
    // False for ordinary rounded panels; true for any shell that can show the
    // notched top (the dynamic island, and PopupBase's notch-capable shell).
    property bool notchCapable: false
    property real notchRadius: 0
    property real notchProgress: 0

    readonly property int outset: 1
    x: root.bodyX - root.outset
    y: root.bodyY - root.outset
    width: root.bodyWidth + root.outset * 2
    height: root.bodyHeight + root.outset * 2

    readonly property real notchP: root.notchCapable ? root.notchProgress : 0
    // Concentric with the shell's corner (same arc centre, one px further).
    readonly property int baseRadius: Math.max(0,
        Math.round(root.shellRadius) + root.outset)
    radius: root.baseRadius
    // Notch mode squares the shell's top corners; the blur must follow, or the
    // see-through corners show a sharp background and look more opaque.
    topLeftRadius: Math.round(root.baseRadius * (1 - root.notchP))
    topRightRadius: Math.round(root.baseRadius * (1 - root.notchP))

    // Same clamp/geometry NotchOutline uses, so the fill and the blur agree at
    // every animated width/height/radius.
    readonly property real notchR: Math.max(0.001,
        Math.min(root.shellRadius, root.bodyWidth / 2, root.bodyHeight / 2))
    readonly property real notchCornerH: root.notchCapable
        ? root.notchR * (1 - root.notchProgress)
            + root.notchRadius * root.notchProgress
        : 0
    readonly property real notchOverhang: root.notchCapable
        ? Math.max(0, root.notchProgress * (root.notchR + root.notchRadius)
            - root.notchR)
        : 0

    NotchBlurCorners {
        bodyX: root.bodyX
        bodyY: root.bodyY
        bodyW: root.bodyWidth
        overhangW: root.notchOverhang
        overhangH: root.notchCornerH
    }
}
