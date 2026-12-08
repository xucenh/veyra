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

    // Cards for the per-card compositor blur regions further down. The host
    // owns ONE layer surface, but the compositor can blur any number of rounded
    // regions inside it; matching each card (instead of the whole column) keeps
    // the blur exactly under the visible cards and leaves the gaps between them
    // unblurred.
    //
    // WHY THIS TABLE IS PRIORITY-ORDERED, NOT INDEXED BY MODEL SLOT:
    // `shownToast` holds BOTH visible and fading-out cards (see
    // Notifications.shownToast), while `maxToasts` only bounds the VISIBLE ones.
    // A fading card keeps its queue slot, so with one toast fading out and a
    // waiting one promoted behind it, a perfectly VISIBLE toast lands at model
    // index 3. Mirrored 1:1 onto three child regions, that toast got no region
    // at all - the whole card came up unblurred, which is the "sometimes the
    // blur does not apply" report. Same after any burst: `fill()` can hide
    // several cards in one pass, pushing every visible card past the cap.
    //
    // So the table is filled visible-first, then fading cards, for the number of
    // child regions the Region block below declares. Every visible card is
    // therefore always covered; a fading card only loses its rect when even the
    // fading overflow is full, i.e. during a burst, where it is already
    // translucent and sliding away.
    readonly property int blurSlots: 6

    property var toastCards: []

    // Rebuilt from the live delegates, never patched one slot at a time: a
    // positional table edited per slot is racy, because vacating an old index
    // can wipe the newcomer that already claimed it.
    function toastSlotsChanged() {
        const visible = [];
        const fading = [];
        for (let i = 0; i < toastRepeater.count; i++) {
            const slot = toastRepeater.itemAt(i);
            if (!slot || !slot.cardItem)
                continue;
            (slot.entry && slot.entry.toastState === "visible" ? visible : fading)
                .push(slot.cardItem);
        }
        const next = [];
        for (let i = 0; i < root.blurSlots; i++) {
            const first = i < visible.length;
            next.push(first ? visible[i]
                : (i - visible.length < fading.length ? fading[i - visible.length] : null));
        }
        root.toastCards = next;
    }

    // The repeater's structural signals, the delegates' index updates and the
    // delegates' own completion do not arrive in a fixed order within one change
    // set, and the model is incubated asynchronously. Rebuild now (correct in
    // the same frame when the order was favourable) and once more after the
    // change set settles; Qt.callLater collapses repeats, so this is one extra
    // pass over the slots.
    function requestToastSlotsChanged() {
        root.toastSlotsChanged();
        Qt.callLater(root.toastSlotsChanged);
    }

    function blurCardAt(index) {
        return root.toastCards[index] || null;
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
            id: toastRepeater
            // ScriptModel + objectProp keeps existing delegates alive when the
            // queue changes, so the slide animations run instead of everything
            // being torn down and rebuilt. In island mode the stack is empty
            // (IslandSurface draws the one toast instead), so no delegate
            // exists.
            model: ScriptModel {
                values: root.islandMode ? [] : Notifications.shownToast.map(e => ({ uid: e.uid, entry: e }))
                objectProp: "uid"
            }

            // Structural changes rebuild the blur table; a move only emits
            // onIndexChanged on the delegates.
            onItemAdded: root.requestToastSlotsChanged()
            onItemRemoved: root.requestToastSlotsChanged()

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

                // The blur region table is rebuilt from these positions on
                // every structural change; a MOVE changes only `index`, hence
                // this hook.
                readonly property alias cardItem: card

                // The table is ordered visible-first, so a card entering or
                // leaving "hiding" changes which cards are covered.
                Connections {
                    target: slot.entry
                    function onToastStateChanged() { root.requestToastSlotsChanged() }
                }

                Component.onCompleted: entered = true
                onIndexChanged: root.requestToastSlotsChanged()
            }
        }
    }

    // Compositor blur for the toast stack (ext-background-effect-v1), the same
    // protocol the bar and every PopupBase panel use — nothing is blurred by
    // QML. One rounded region per card, each following that card's animated
    // x/y/opacity, so the blur is exactly under the card and not a painted
    // column behind the gaps.
    //
    // The slot count matches ToastHost.blurSlots and is DELIBERATELY larger
    // than maxToasts (3): `shownToast` also holds fading-out cards, so more
    // cards can be on screen at once than maxToasts. Empty slots contribute a
    // zero-size rect, which is free.
    BackgroundEffect.blurRegion: (Settings.shellBlur && !root.islandMode
        && root.shown.length > 0 && !Screenshot.regionActive) ? toastBlurRegion : null

    Region {
        id: toastBlurRegion

        ToastBlurRegion { card: root.blurCardAt(0); columnRoot: column }
        ToastBlurRegion { card: root.blurCardAt(1); columnRoot: column }
        ToastBlurRegion { card: root.blurCardAt(2); columnRoot: column }
        ToastBlurRegion { card: root.blurCardAt(3); columnRoot: column }
        ToastBlurRegion { card: root.blurCardAt(4); columnRoot: column }
        ToastBlurRegion { card: root.blurCardAt(5); columnRoot: column }
    }
}
