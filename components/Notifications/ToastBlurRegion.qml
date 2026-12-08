import QtQuick
import Quickshell
import qs.services

// Compositor blur for ONE toast card (ext-background-effect-v1).
//
// The host owns a single layer surface, but the compositor blurs any number of
// rounded rects inside it, so every card gets its own region and the gaps
// between cards stay sharp instead of showing a blurred column.
//
// Geometry is ABSOLUTE WINDOW COORDINATES bound to the card's animated x/y.
// Do NOT switch this to `Region.item: someItem`: `PendingRegion` re-reads the
// item only when the ITEM's own x/y/width/height change (region.cpp connects
// nothing else), so a region following an animated ANCESTOR silently stops
// updating. Binding x/y/width/height makes the region rebuild exactly when the
// numbers move - including every frame of the slide.
//
// `card` is the card's IDENTITY, not its index: the region keeps following that
// card wherever the queue moves it, so a model reorder needs no notification,
// and `live` collapses the rect instead of unsetting `item` on each fade.
Region {
    id: root

    // The NotificationToast this region follows; null when the slot is empty.
    property var card: null
    // The toast column (`column` in ToastHost.qml), the card's scene origin.
    property var columnRoot: null

    // Only a card that is actually on screen contributes a blur region; a
    // fading-out card drops its rect with its opacity.
    readonly property var live: (root.card && root.card.visible
        && root.card.opacity > 0.05) ? root.card : null

    // 1 px OUTSIDE the card, radius grown with it - the same rule as the bar
    // and every popup. Region rasterizes its rounded rect INWARD, so an exact
    // (or inset) rect leaves an unblurred rim along the border and a sharp
    // crescent in each corner of the translucent card; the extra blur lands on
    // the wallpaper outside the card, where it is invisible.
    readonly property int outset: 1

    // Concentric with the drawn fill: the card's own radius is the SAME source
    // its Rectangle paints with, so the blur can never cut inside the card's
    // corner arcs at any roundness setting.
    readonly property real cardRadius:
        root.live ? root.live.cardRadius : Radii.fixed(24)

    readonly property real sceneX: (root.live && root.card.parent && root.columnRoot)
        ? root.columnRoot.x + root.card.parent.x + root.card.x : 0
    readonly property real sceneY: (root.live && root.card.parent && root.columnRoot)
        ? root.columnRoot.y + root.card.parent.y + root.card.y : 0

    x: Math.round(root.sceneX) - root.outset
    y: Math.round(root.sceneY) - root.outset
    width: root.live ? Math.max(0, Math.round(root.live.width) + root.outset * 2) : 0
    height: root.live ? Math.max(0, Math.round(root.live.height) + root.outset * 2) : 0
    radius: Math.max(0, Math.round(root.cardRadius) + root.outset)
}
