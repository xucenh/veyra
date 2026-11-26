import QtQuick
import qs.services

// Minimal workspace strip for the dynamic island's LEFT edge: one small dot per
// workspace, the active/focused one elongated VERTICALLY while its width stays
// the same. There is NO sliding pill — the dot itself carries the state and its
// height eases between the two sizes.
//
// Overflow / scrolling:
//   - The strip sizes to its content and stays flush left when it fits.
//   - When the content is wider than `availableWidth` the viewport clips it and
//     the content slides so the ACTIVE workspace is CENTERED (the wallpaper
//     picker's carousel rule), but the offset is CLAMPED to the content bounds:
//     the first dot can never leave the left edge and the last dot can never
//     leave the right edge. This is a normal clamped scroll, not the picker's
//     wrapping carousel — at the ends nothing is centered, the end dot is flush.
//   - Dots that are only partially visible past a clip edge fade out, so a
//     crowded side reads as "more workspaces over here" instead of a hard cut;
//     a horizontal wheel / trackpad gesture scrolls the strip to reach and click
//     them. Any workspace change re-centers on the new active dot.
Item {
    id: root

    required property int barHeight
    // Plain data from the compositor backends (WorkspacesNiri/Hyprland):
    // { key, active, focused, urgent, ... }. Labels/width are not used.
    property var entries: []
    // Width the island grants this widget. 0 = unconstrained (never scrolls).
    property real availableWidth: 0

    signal activated(key: var)

    readonly property int dotW: Math.max(4, Math.round(barHeight * 0.16))
    readonly property int dotH: root.dotW
    readonly property int activeH: Math.round(barHeight * 0.5 / 1.3)
    // Proportional to the dot, not the bar: the gaps stay tight so the small
    // pill fits as many workspaces as possible before it has to scroll.
    readonly property int gap: Math.max(3, Math.round(root.dotW * 0.85))
    readonly property int slotW: root.dotW + root.gap

    // (n - 1) slots + the last dot: no trailing gap, so the rightmost dot can
    // sit exactly on the right clip edge.
    readonly property real contentWidth: root.entries.length > 0
        ? (root.entries.length - 1) * root.slotW + root.dotW : 0
    readonly property real viewportWidth: root.availableWidth > 0
        ? Math.min(root.contentWidth, root.availableWidth) : root.contentWidth
    readonly property bool overflowing: root.contentWidth > root.viewportWidth + 0.5
    readonly property real maxOffset: Math.max(0, root.contentWidth - root.viewportWidth)

    implicitWidth: root.viewportWidth
    implicitHeight: root.barHeight
    // Explicit size (not only implicit): a Loader-created item is otherwise
    // 0x0, and the widget HoverHandler below needs a real hit area.
    width: root.viewportWidth
    height: root.barHeight

    // The visible workspace of this bar's monitor (exactly one per monitor).
    readonly property int activeIndex: {
        for (let i = 0; i < root.entries.length; i++) {
            if (root.entries[i] && root.entries[i].active)
                return i;
        }
        return -1;
    }

    function entryCenter(i) {
        return i * root.slotW + root.dotW / 2;
    }

    // Center the active dot, clamped so the strip never scrolls past its ends.
    function centeredOffset() {
        if (!root.overflowing || root.activeIndex < 0)
            return 0;
        return Math.max(0, Math.min(root.maxOffset,
            root.entryCenter(root.activeIndex) - root.viewportWidth / 2));
    }

    property real offset: 0
    property real wheelAccum: 0

    function recenter() {
        root.offset = root.centeredOffset();
    }

    function scrollBy(delta) {
        if (!root.overflowing)
            return;
        root.offset = Math.max(0, Math.min(root.maxOffset, root.offset + delta));
    }

    Behavior on offset {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }

    onActiveIndexChanged: root.recenter()
    onContentWidthChanged: root.recenter()
    onViewportWidthChanged: root.recenter()
    Component.onCompleted: root.recenter()

    // Whole-widget hover: the entire strip pops as one unit. The hit area is an
    // INVISIBLE catcher padded beyond the layout rect, because a hover region
    // equal to the rect would end exactly where the enlarged dots reach: moving
    // onto the grown left/right edge left the region, un-hovered, shrank, and
    // re-entered — a flicker loop at both ends. The pad is at least the scale
    // growth (viewportWidth * 0.15 on each side) plus a couple px, so every
    // visible pixel of the enlarged strip stays inside its own hit area.
    //
    // The catcher WRAPS the strip (it is an ancestor, not a sibling): hovering a
    // dot must keep the widget hover alive. It carries only a HoverHandler, so
    // it never swallows clicks from the dots' MouseAreas.
    readonly property real hoverPad: Math.max(6, Math.ceil(root.viewportWidth * 0.15) + 2)

    Item {
        id: hoverCatcher
        anchors.fill: parent
        anchors.margins: -root.hoverPad

        HoverHandler {
            id: widgetHover
        }

        Item {
            id: scaler
            // Back inside the layout rect: the catcher is enlarged, the visual
            // (and therefore the scale origin) stays exactly on the strip.
            x: root.hoverPad
            y: root.hoverPad
            width: root.viewportWidth
            height: root.barHeight
            scale: widgetHover.hovered ? 1.3 : 1
            transformOrigin: Item.Center

            Behavior on scale {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.OutCubic
                }
            }

            Item {
                id: viewport
                width: root.viewportWidth
                height: root.barHeight
                clip: true

                Item {
                    id: content
                    x: -root.offset
                    width: root.contentWidth
                    height: root.barHeight

                    Repeater {
                        model: root.entries.length

                        Item {
                            id: slot
                            required property int index

                            readonly property var entry: root.entries[index] || null
                            readonly property bool active: slot.entry ? !!slot.entry.active : false
                            readonly property bool focused: slot.entry ? !!slot.entry.focused : false
                            readonly property bool urgent: slot.entry ? !!slot.entry.urgent : false
                            readonly property bool emphasized: slot.active || slot.focused

                            // Distance from the dot's edges to the clip box. Negative =
                            // that side is cut off; fade the dot proportionally so an
                            // edge reads as "there is more" instead of a hard chop.
                            readonly property real fadeWidth: root.dotW * 2.5
                            readonly property real leftGap: root.entryCenter(slot.index) - root.dotW / 2 - root.offset
                            readonly property real rightGap: root.viewportWidth - root.entryCenter(slot.index) - root.dotW / 2 + root.offset
                            readonly property real leftFade: slot.leftGap >= 0 ? 1
                                : Math.max(0, 1 + slot.leftGap / slot.fadeWidth)
                            readonly property real rightFade: slot.rightGap >= 0 ? 1
                                : Math.max(0, 1 + slot.rightGap / slot.fadeWidth)

                            // The slot includes the trailing gap so the click target is
                            // dot + gap wide (a 6 px circle alone is hard to hit).
                            width: root.slotW
                            height: root.barHeight
                            x: slot.index * root.slotW
                            opacity: root.overflowing ? Math.min(slot.leftFade, slot.rightFade) : 1
                            // A dot faded out past the clip edge must not keep a live
                            // click target on the edge.
                            enabled: slot.opacity > 0.05

                            Rectangle {
                                id: dot
                                x: 0
                                anchors.verticalCenter: parent.verticalCenter
                                width: root.dotW
                                height: slot.emphasized ? root.activeH : root.dotH
                                radius: Radii.pill(width)
                                color: slot.emphasized
                                    ? (slot.focused ? Colors.primary : Colors.secondary)
                                    : (slot.urgent ? Colors.error : Colors.on_surface_variant)
                                // Uniform hover pop (width AND height) — the state size
                                // itself stays defined by height above, so a hovered dot
                                // returns to its exact normal/active height on exit.
                                // Centered origin keeps the dot on its slot position;
                                // `z` lifts it over neighbouring dots while enlarged.
                                scale: slotArea.containsMouse ? 1.3 : 1
                                z: slotArea.containsMouse ? 1 : 0

                                Behavior on scale {
                                    enabled: Settings.animationsEnabled
                                    NumberAnimation {
                                        duration: 150
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                Behavior on height {
                                    enabled: Settings.animationsEnabled
                                    NumberAnimation {
                                        duration: 220
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                Behavior on color {
                                    enabled: Settings.animationsEnabled
                                    ColorAnimation {
                                        duration: 200
                                        easing.type: Easing.InOutQuad
                                    }
                                }
                            }

                            MouseArea {
                                id: slotArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.activated(slot.entry ? slot.entry.key : null)
                            }
                        }
                    }
                }

                // Wheel/trackpad scrolling only matters when the strip overflows: one
                // notch per dot, pixel deltas 1:1 for smooth trackpads. Scrolling is
                // clamped, so the ends stay flush; focusing a workspace re-centers.
                WheelHandler {
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: event => {
                        if (!root.overflowing) {
                            event.accepted = false;
                            return;
                        }
                        const dx = event.angleDelta.x, dy = event.angleDelta.y;
                        if (dx !== 0 || dy !== 0) {
                            root.wheelAccum += Math.abs(dx) >= Math.abs(dy) ? dx : -dy;
                            if (Math.abs(root.wheelAccum) >= 120) {
                                root.scrollBy((root.wheelAccum > 0 ? 1 : -1) * root.slotW);
                                root.wheelAccum = 0;
                            }
                        } else {
                            const px = event.pixelDelta.x, py = event.pixelDelta.y;
                            root.scrollBy(Math.abs(px) >= Math.abs(py) ? px : -py);
                        }
                        event.accepted = true;
                    }
                }
            }
        }
    }
}
