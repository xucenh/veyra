import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services

// Notification toasts, top-center under the bar, primary monitor only.
//
// A dedicated overlay window is used instead of PopupBase because toasts must
// never take keyboard focus (you keep typing in your app) and the bar surface is
// only one bar-height tall.
//
// Behaviour:
//   - the queue is newest-first, so a fresh toast lands at the TOP and pushes
//     the older ones down;
//   - when the screen is full the OLDEST toast is hidden immediately (see
//     Notifications.fill) instead of making the newcomer wait for an expiry;
//   - card sizes come from `entry.cardHeight`, reported by each card, so the
//     column positions and the window height always agree.
//
// Two things keep this window from interfering with anything else:
//   - `margins.top` moves the whole layer surface BELOW the bar;
//   - `mask` limits the input region to the toast column.
//
// The surface is mapped on the first toast and never unmapped or resized
// afterwards: a surface map/unmap cycle (and a layer-surface resize, which
// reconfigures it) is what triggers the Qt 6.12 `QPlatformScreen::screen()`
// crash — and toasts are the most frequent surface cycle this shell would
// otherwise have. Idle = empty input mask; the toast column still slides/fades
// inside the fixed surface. It is NOT mapped at boot: an always-empty overlay
// surface is a whole QQuickWindow + GL context, which the first frames should
// not pay for.
PanelWindow {
    id: root

    readonly property var targetScreen: {
        for (const s of Quickshell.screens) {
            if (s.name === "eDP-1")
                return s;
        }
        return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null;
    }

    screen: root.targetScreen

    readonly property int barHeight: Settings.barHeight
    readonly property int gap: Notifications.toastGap

    // Screen-space list, newest first — the same order as the model.
    readonly property var shown: Notifications.shownToast

    function slotHeight(i) {
        const e = root.shown[i];
        return e ? Math.max(1, e.cardHeight) : 0;
    }

    function slotY(i) {
        let y = 0;
        for (let k = 0; k < i && k < root.shown.length; k++)
            y += root.slotHeight(k) + root.gap;
        return y;
    }

    readonly property int contentHeight: {
        let h = 0;
        for (let k = 0; k < root.shown.length; k++) {
            h += root.slotHeight(k);
            if (k > 0)
                h += root.gap;
        }
        return h;
    }

    // The surface may only shrink AFTER the slides have finished, otherwise
    // cards moving up into the freed space would be clipped mid-animation.
    // It grows immediately (top anchored, transparent) so nothing is cut.
    property real displayHeight: 0
    onContentHeightChanged: {
        if (contentHeight > displayHeight)
            displayHeight = contentHeight;
        else
            shrinkTimer.restart();
    }

    Timer {
        id: shrinkTimer
        interval: Settings.animationsEnabled ? 400 : 0
        onTriggered: root.displayHeight = root.contentHeight
    }

    // Queue non-empty (newest first). Only gates the MASK — see above.
    readonly property bool showing: Notifications.toastModel.length > 0

    // Mapped on the FIRST toast, then never unmapped (crash rule: cycles are
    // the hazard, the first map is not). A strip that is empty for hours must
    // not add a QQuickWindow + GL context to the boot surface set.
    property bool armed: false
    onShownChanged: if (shown.length > 0) armed = true

    visible: root.armed

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-toasts"
    // ONLY writer of the layer keyboard interactivity: `focusable` would write
    // the same property (setFocusable(true) => OnDemand) and niri focuses a
    // mapped on-demand surface, stealing the keyboard at startup.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
        top: true
        left: true
        right: true
    }

    // Start below the bar instead of on top of it.
    margins.top: root.barHeight + 12

    // Fixed for the lifetime of the surface: tall enough for every toast slot,
    // never bound to the queue (a resize reconfigures the layer surface).
    implicitHeight: root.screen ? Math.max(1, root.screen.height - root.barHeight - 12) : 600

    // Only the toast column is interactive; the rest of the strip is
    // click-through. Explicit geometry so the region follows the dynamic column.
    // Nothing above the zone-select freeze may take input: this surface maps
    // after that overlay, so during a freeze the mask goes empty and the live
    // column hides (the toast is not in the frozen image, and the drag belongs
    // to the overlay).
    mask: (root.showing && !Screenshot.regionActive) ? toastMask : emptyMask

    Region {
        id: toastMask
        x: Math.round(column.x)
        y: Math.round(column.y)
        width: Math.round(column.width)
        height: Math.max(1, Math.round(root.displayHeight))
    }

    Region {
        id: emptyMask
        width: 0
        height: 0
    }

    Item {
        id: column
        width: 400
        visible: !Screenshot.regionActive
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        height: root.contentHeight

        Repeater {
            // ScriptModel + objectProp keeps existing delegates alive when the
            // queue changes, so the slide animations run instead of everything
            // being torn down and rebuilt.
            model: ScriptModel {
                values: Notifications.shownToast.map(e => ({ uid: e.uid, entry: e }))
                objectProp: "uid"
            }

            delegate: Item {
                id: slot
                required property var modelData
                required property int index

                readonly property var entry: modelData.entry

                width: column.width
                height: Math.max(1, entry.cardHeight)
                x: 0
                y: root.slotY(index)

                Behavior on y {
                    enabled: Settings.animationsEnabled
                    NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
                }

                NotificationToast {
                    id: card
                    width: slot.width
                    height: slot.height
                    entry: slot.entry

                    // Hiding toasts slide up out of the column while fading.
                    y: slot.entry.toastState === "hiding" ? -height : 0
                    opacity: slot.entered ? (slot.entry.toastState === "hiding" ? 0 : 1) : 0

                    Behavior on y {
                        enabled: Settings.animationsEnabled
                        NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        enabled: Settings.animationsEnabled
                        NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
                    }
                }

                property bool entered: false
                Component.onCompleted: entered = true
            }
        }
    }
}
