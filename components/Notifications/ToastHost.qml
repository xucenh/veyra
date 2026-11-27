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

    // In dynamic island mode the newest toast is drawn inside the island
    // surface (IslandSurface.qml) instead of this stacked surface. The host
    // stays idle: no column, no input mask, no blur, and it is never armed, so
    // an island-only session never pays for this extra QQuickWindow.
    readonly property bool islandMode: Settings.dynamicIslandMode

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
        if (root.islandMode)
            return 0;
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

    // Queue non-empty (newest first) and not delegated to the island. Only
    // gates the MASK — see above.
    readonly property bool showing: !root.islandMode && Notifications.toastModel.length > 0

    // Card items by index, for the per-card compositor blur regions further
    // down. The host owns ONE layer surface, but the compositor can blur any
    // number of rounded regions inside it; matching each card (instead of the
    // whole column) keeps the blur exactly under the visible cards and leaves
    // the gaps between them unblurred.
    property var toastCards: []

    function setToastCard(index, item) {
        const next = root.toastCards.slice();
        for (let i = 0; i < next.length; i++) {
            if (next[i] === item)
                next[i] = null;
        }
        next[index] = item;
        root.toastCards = next;
    }

    function clearToastCard(index, item) {
        if (root.toastCards[index] !== item)
            return;
        const next = root.toastCards.slice();
        next[index] = null;
        root.toastCards = next;
    }

    // Only a card that is actually on screen contributes a blur region;
    // fading-out cards drop theirs with their opacity.
    function blurCardAt(index) {
        const card = root.toastCards[index];
        return (card && card.visible && card.opacity > 0.05) ? card : null;
    }

    // One px OUTSIDE the card, radius grown with it — the same rule as the bar
    // and every popup. The card fill is translucent and Region rasterizes its
    // rounded rect inward, so an inset (or even exact) rect leaves a rim of
    // unblurred backdrop along the border and at the corners; the extra blur
    // lands on the wallpaper outside the card, where it is invisible. The probe
    // follows the slot/card geometry (x, y, width, height are all reactive,
    // including the y animations).
    readonly property int toastBlurOutset: 1

    function toastBlurX(card) {
        return (card && card.parent)
            ? column.x + card.parent.x + card.x - root.toastBlurOutset : 0;
    }
    function toastBlurY(card) {
        return (card && card.parent)
            ? column.y + card.parent.y + card.y - root.toastBlurOutset : 0;
    }
    function toastBlurWidth(card) {
        return card ? Math.max(0, card.width + root.toastBlurOutset * 2) : 0;
    }
    function toastBlurHeight(card) {
        return card ? Math.max(0, card.height + root.toastBlurOutset * 2) : 0;
    }

    // Mapped on the FIRST toast, then never unmapped (crash rule: cycles are
    // the hazard, the first map is not). A strip that is empty for hours must
    // not add a QQuickWindow + GL context to the boot surface set.
    property bool armed: false
    onShownChanged: if (shown.length > 0 && !root.islandMode) armed = true
    // Leaving island mode while a toast is still on screen must hand it back to
    // this stack; without this it would never arm (the island produced it, no
    // `shown` change happened).
    onIslandModeChanged: if (!root.islandMode && root.shown.length > 0) root.armed = true

    visible: root.armed

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    WlrLayershell.layer: WlrLayer.Overlay
    // Shares the panel namespace on purpose: niri's shell-blur layer rule
    // (bar|popups, non-xray) then applies to toasts exactly as to every panel.
    WlrLayershell.namespace: "quickshell-popups"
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
        width: Notifications.toastWidth
        visible: !Screenshot.regionActive && !root.islandMode
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        height: root.contentHeight

        Repeater {
            // ScriptModel + objectProp keeps existing delegates alive when the
            // queue changes, so the slide animations run instead of everything
            // being torn down and rebuilt. In island mode the stack is empty
            // (IslandSurface draws the one toast instead), so no delegate
            // exists.
            model: ScriptModel {
                values: root.islandMode ? [] : Notifications.shownToast.map(e => ({ uid: e.uid, entry: e }))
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

                // The blur regions at the bottom of this file follow the
                // card items, so every card publishes itself here and
                // republishes when the model reorders its index.
                property int registeredIndex: -1

                function syncCardRegistration() {
                    if (slot.registeredIndex >= 0 && slot.registeredIndex !== slot.index)
                        root.clearToastCard(slot.registeredIndex, card);
                    slot.registeredIndex = slot.index;
                    root.setToastCard(slot.index, card);
                }

                Component.onCompleted: {
                    entered = true;
                    slot.syncCardRegistration();
                }
                onIndexChanged: slot.syncCardRegistration()
                Component.onDestruction: {
                    if (slot.registeredIndex >= 0)
                        root.clearToastCard(slot.registeredIndex, card);
                }
            }
        }
    }

    // Compositor blur for the toast stack (ext-background-effect-v1), the same
    // protocol the bar and every PopupBase panel use — nothing is blurred by
    // QML. One rounded region per card (Notifications.maxToasts = 3), each
    // following the card's animated y/opacity, so the blur is exactly under
    // the card and not a painted column behind the gaps.
    BackgroundEffect.blurRegion: (Settings.shellBlur && !root.islandMode
        && root.shown.length > 0 && !Screenshot.regionActive) ? toastBlurRegion : null

    Item {
        id: toastBlurProbe0
        readonly property var card: root.toastCards[0] || null
        x: root.toastBlurX(card)
        y: root.toastBlurY(card)
        width: root.toastBlurWidth(card)
        height: root.toastBlurHeight(card)
    }
    Item {
        id: toastBlurProbe1
        readonly property var card: root.toastCards[1] || null
        x: root.toastBlurX(card)
        y: root.toastBlurY(card)
        width: root.toastBlurWidth(card)
        height: root.toastBlurHeight(card)
    }
    Item {
        id: toastBlurProbe2
        readonly property var card: root.toastCards[2] || null
        x: root.toastBlurX(card)
        y: root.toastBlurY(card)
        width: root.toastBlurWidth(card)
        height: root.toastBlurHeight(card)
    }

    Region {
        id: toastBlurRegion
        Region {
            item: root.blurCardAt(0) ? toastBlurProbe0 : null
            radius: Math.max(0, Math.round(Radii.fixed(24)) + root.toastBlurOutset)
        }
        Region {
            item: root.blurCardAt(1) ? toastBlurProbe1 : null
            radius: Math.max(0, Math.round(Radii.fixed(24)) + root.toastBlurOutset)
        }
        Region {
            item: root.blurCardAt(2) ? toastBlurProbe2 : null
            radius: Math.max(0, Math.round(Radii.fixed(24)) + root.toastBlurOutset)
        }
    }
}
