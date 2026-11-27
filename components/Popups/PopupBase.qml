import QtQuick
import Quickshell
import Quickshell.Wayland
import QtQuick.Effects
import QtQuick.Shapes
import qs.services

// Shared popup surface: a PanelWindow on WlrLayer.Overlay. The layer is OURS —
// it never inherits the anchor window's layer. (PopupWindow has no layer prop
// of its own: it copies its anchor's, which parked every popup on Top — under
// fullscreen windows and out of the scroll overview — while ToastHost's
// Overlay PanelWindow stayed visible. Same surface pattern as ToastHost.)
//
// The anchor window is a pure GEOMETRY reference (screen, bar height, top
// margin for seat math). Changing it never moves us off Overlay.
//
// The surface spans the full screen width (left+right anchors) and never
// moves; the shell (+ shadow) travels inside it via shellShiftX, so seating
// costs zero compositor repositions — only a scenegraph texture transform.
PanelWindow {
    id: root

    color: "transparent"

    default property alias content: shell.data

    property var anchorWindow: null
    property var anchorItem: null

    // Mapping base for anchor items. The bar content lives in BarPopup (a raw
    // PopupWindow covering the panel exactly), so anchor items map against
    // its contentBase, whose coordinates equal panel-local ones. Null falls
    // back to the anchor window's own contentItem.
    property var anchorContentItem: null

    // Explicit horizontal center for the panel, in anchor-window-local
    // coordinates. -1 = automatic: the anchor item's center, or the bar's
    // center when there is no item. Set via openAt(x) (control center opens
    // under the right-click point); plain open() resets it, so IPC toggles
    // always land centered.
    property real anchorCenterX: -1

    property int barHeight: 36

    // Distance from the bar to every popup. Single source of truth so all
    // panels share the same offset; do NOT redeclare this in derived popups.
    property real barGap: 5
    // Minimum gap between the visible panel and the screen's left/right
    // edges. The clamp in seatShiftFor enforces it, so edge trays (e.g.
    // battery) never let their panel touch or cross the screen edge.
    property real edgeMargin: 8
    // Panels follow the global shape knob; derived popups may override.
    // `shellRadius` is the ANIMATED mirror of this value (same role as
    // settledWidth for the width): a popup that grows out of a seed rect eases
    // its corners from the seed's radius to this one instead of snapping. It is
    // explicitly synced (never a binding) because openInternal drives it too.
    property real radius: Radii.fixed(32)
    property real shellRadius: root.radius
    onRadiusChanged: root.shellRadius = root.radius
    Behavior on shellRadius {
        enabled: (root.isOpen || root.closing) && Settings.animationsEnabled
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }
    property real popInOffset: barGap

    // ── notch attach (opt-in: the dynamic island shell) ──────────────────
    // When `notchCapable`, the shell background is drawn by a Shape instead of
    // the Rectangle (which stays for geometry/clipping/content only). The Shape
    // can overhang the body rect, so the panel follows the island pill's shape:
    // its top edge widens by `notchRadius` per side and joins the screen edge
    // with the same concave fillet when `notchProgress` is 1 (island flush),
    // while the border and fill keep the exact same colours/widths. At
    // progress 0 the path is the ordinary rounded panel, so a floating island
    // (gap > 0) is unchanged.
    property bool notchCapable: false
    property real notchRadius: 0
    property real notchProgress: 0
    readonly property bool notchDrawn: root.notchCapable
    Behavior on notchProgress {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }

    // ── grow-out-of-a-seed open (opt-in) ─────────────────────────────────
    // A surface can map at an existing small rect and ease to the content size
    // instead of starting from zero and fading in at full size. The dynamic
    // island host uses this to visibly expand out of the bar's island pill.
    // Width/height/radius of that seed rect; a NEGATIVE value = disabled (the
    // normal measure-then-fade open, byte-identical to before).
    property real openSeedWidth: -1
    property real openSeedHeight: -1
    property real openSeedRadius: -1
    readonly property bool seeded: root.openSeedWidth >= 0
        || root.openSeedHeight >= 0 || root.openSeedRadius >= 0

    // Transparent margin between the visible panel and the window surface edge.
    // The rounded panel must NOT touch the surface boundary: when it does, the
    // antialiased edge lands on the last pixel column and the compositor's
    // damage tracking leaves a stale 1px vertical line until the window hides.
    // Inset the shell and let the window be `elevationMargin` larger on all
    // sides. The margin also hosts the drop shadow: its softness + spread +
    // offset are capped at this 40px by Settings, so the frame always clears
    // it.
    // Seat math (`seatShiftFor`), implicit sizes and the shell anchors
    // below all derive from this one value, so growing it moves nothing.
    property real elevationMargin: 40

    property bool focusGrab: true
    // Suspends the focus grab without closing (tray menus focus their own
    // window while open). Set via suspendGrab(), never by assigning
    // focusGrab — content inside a shared host must not touch the grab.
    property bool grabSuspended: false
    property bool isOpen: false
    // True while a seeded popup (see openSeedWidth) is animating back INTO its
    // seed rect after close(). Keeps the shell opaque and its size Behaviors
    // enabled until the shrink settles, so the panel appears to collapse into
    // the island instead of fading out. Never set for normal popups.
    property bool closing: false

    // The zone-select overlay owns the screen while its freeze image is up.
    // This surface was mapped LATER than that overlay (map order == stacking
    // order inside the Overlay layer), so during a freeze it must draw nothing
    // (the frozen image already contains the panel), take no input (the drag
    // belongs to the overlay) and hold no keyboard/grab (Esc belongs to the
    // overlay). Without this a panel opened after a screenshot would sit on
    // top of the freeze and swallow the selection.
    readonly property bool frozenOut: Screenshot.regionActive

    // Emitted when the close animation finished (the surface stays mapped, so
    // there is no `visibleChanged` for consumers to hang cleanup off).
    signal closeSettled()

    property color contentColor: Colors.surface
    property color contentBorderColor: Settings.borderColor
    property real contentBorderWidth: Settings.border

    property real contentWidth: 0
    property real contentHeight: 0

    // Mapped on the FIRST open, then never unmapped. The Qt 6.12 crash rule is
    // about map/unmap CYCLES, not about the first map: this surface still maps
    // exactly once per shell lifetime, but no longer while the shell boots.
    // Every PanelWindow is its own QQuickWindow = its own GL context plus that
    // context's shader compiles, and the idle popup surfaces per screen were a
    // large part of the boot cost on power-saver clocks.
    property bool armed: false
    visible: root.armed

    screen: root.anchorWindow ? root.anchorWindow.screen : null

    anchors {
        top: true
        left: true
        right: true
    }
    // Surface top on screen = bar bottom edge + barGap - elevationMargin, so
    // the panel's top edge (not the surface's) sits `barGap` below the bar.
    // Bar bottom = its top inset + the visible bar height (NOT the anchor
    // window's height: the bar surface is taller than the pill for its shadow
    // frame). The inset is drawn INSIDE the bar surface (BarPopup), so it is
    // NOT in the bar's layer-shell margins.
    // Derived popups may REPLACE this by assigning `surfaceTopMargin` (a
    // popup anchored to something other than the bar bottom, e.g. the island
    // host, which grows out of the pill's own rect).
    property real surfaceTopMargin: root.barTopInset + root.barHeight
        + root.barGap - root.elevationMargin
    margins.top: root.surfaceTopMargin

    // Top edge of the visible shell inside the surface. Every popup insets its
    // shell by the elevation margin so the drop shadow has room; the island
    // host pins its shell to the screen edge instead (the pill is up there and
    // a negative layer margin is not worth the risk).
    property real shellTopMargin: root.elevationMargin

    // Top inset of the bar pill: floating keeps a gap, sticky hugs the edge.
    readonly property real barTopInset: Settings.barFloating ? Settings.barTopGap : 0

    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    // NEVER bind `focusable` here: quickshell maps PanelWindow.focusable onto the
    // SAME wlr-layer-shell keyboard_interactivity as WlrLayershell.keyboardFocus
    // (setFocusable(true) => OnDemand). Two writers on one property meant the
    // last evaluation won, so a CLOSED popup surface (they stay mapped once
    // armed) could end up on-demand — and niri focuses an
    // on-demand layer surface the moment it MAPS, which stole keyboard focus at
    // shell startup (niri then reports no focused window: no taskbar pill, keys
    // going nowhere). The OSD must never steal typing focus (focusGrab: false).
    // keyboardFocus below is the ONLY writer.

    // A popup "held" in the compositor sense: open, grabbing, not suspended
    // (a tray menu owns focus while open). Drives the Hyprland grab and the
    // niri click-catcher below. Deliberately NOT the niri keyboard focus —
    // see niriKeyboardHeld.
    readonly property bool grabbing: root.isOpen && root.focusGrab
        && !root.grabSuspended && !root.frozenOut

    // niri keyboard focus ignores grabSuspended. niri ungrabs ALL popups of a
    // surface whenever the keyboard-focus surface changes (update_keyboard_focus
    // -> PopupUngrabStrategy::All in niri.rs), and a menu's popup grab counts as
    // focus staying on the grab ROOT surface. Dropping to None the moment a
    // tray menu maps therefore dismissed it a few ms after it opened. Keeping
    // Exclusive only ever re-affirms the current focus surface, so the menu
    // survives. Hyprland still needs the suspend (its grab clears on the menu's
    // focus steal), so only niri gets this variant.
    readonly property bool niriKeyboardHeld: root.isOpen && root.focusGrab
        && !root.frozenOut
    // Hyprland gets keyboard focus from HyprlandFocusGrab (loaded below); its
    // layer interactivity is only what the compositor uses for the click path.
    // niri has no grab protocol, so the surface itself asks for exclusive
    // keyboard focus while open — on-demand would leave keys dead until the
    // first click, which breaks every panel's type-to-filter.
    // Closed => None on BOTH sessions (see the note above).
    WlrLayershell.keyboardFocus: Session.isNiri
        ? (root.niriKeyboardHeld ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None)
        : (root.grabbing ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-popups"

    // Largest surface we may ever need. The surface is sized ONCE per open to
    // this and never resized while open: resizing a layer-shell surface makes
    // the compositor reconfigure/map it, which flashes the panel (content
    // disappears for a frame and redraws). A tall transparent surface costs
    // nothing — the panel is anchored to its top, `mask` clips input to the
    // shell, and everything below is click-through.
    readonly property real panelMaxHeight: {
        const scr = root.screen || (root.anchorWindow ? root.anchorWindow.screen : null);
        const scrH = scr ? scr.height : 720;
        return Math.max(200, scrH - root.barHeight - root.barGap - 24);
    }

    // Fixed for the lifetime of a given open. Set in onOpen, never on content
    // change, so the surface is never reconfigured mid-animation.
    property real windowHeight: 0
    // Width is forced to the screen width by the left+right anchors; only the
    // height comes from here (top anchor alone).
    implicitHeight: Math.max(root.windowHeight + root.elevationMargin * 2, 1)

    // Visible shell height. The shell binds to this, and its `Behavior on
    // height` smooths every change, so list add/remove and view swaps ease in
    // together with no debounce delay.
    property real settledHeight: 0

    // Visible shell width, the exact mirror of settledHeight: content swaps
    // (launcher 520 <-> clipboard 640) ease the shell wider/narrower instead
    // of snapping. The shell is horizontally centered (see below), so it
    // grows/shrinks symmetrically around the seat while the width eases.
    property real settledWidth: 0

    // Seed rect size of the CURRENT seeded open (see openSeedWidth). Snapshot
    // once per open so a Settings change mid-animation cannot move the target;
    // `-1` for normal popups. The shell starts at this rect and eases to the
    // measured content. No seed POSITION: the shell is horizontally centered on
    // the surface and shares its top edge with the seed (both are the pill's
    // own center and top), so growing out of it needs no translate.
    property real seedWidth: -1
    property real seedHeight: -1
    property real seedRadius: -1
    // Seed dimensions actually handed to the shell. A popup may seed only some
    // of them; `-1` falls back to the measured content, and a negative value can
    // never reach the shell (a negative width would collapse it).
    readonly property real seedW: root.seedWidth >= 0 ? root.seedWidth
        : Math.max(0, root.contentWidth)
    readonly property real seedH: root.seedHeight >= 0 ? root.seedHeight
        : Math.max(0, root.contentHeight)

    Component.onCompleted: {
        root.settledHeight = root.contentHeight;
        root.settledWidth = root.contentWidth;
        root.windowHeight = root.panelMaxHeight;
    }

    // While NOT open a seeded popup must not adopt whatever content size happens
    // to be reported: during the closing shrink the panel is deactivated (its
    // content collapses) and after close the loader is torn down (contentWidth
    // drops to 0). Either would yank the shell away from the seed mid-animation.
    // It keeps the seed until openInternal takes over; normal popups track
    // content as before.
    onContentHeightChanged: {
        if (root.seeded && !root.isOpen)
            return;
        root.settledHeight = root.contentHeight;
    }
    onContentWidthChanged: {
        if (root.seeded && !root.isOpen)
            return;
        root.settledWidth = root.contentWidth;
    }

    // Horizontal offset of the shell (and its shadow) from the surface
    // center. The surface never moves — every seat, swap and glide is a
    // scenegraph transform. Standalone popups set it once in updateSeat();
    // the shared host drives it per panel (seatShiftFor below).
    property real shellShiftX: 0

    // Open/close animates only a `Translate` and a fade. The surface is already
    // a fixed tall size (see above), so opening never resizes the window.
    //
    // Seeded popups never fade or slide: they swap in place at the seed rect
    // (the surface they grow out of hides itself at the same moment, so the
    // swap is invisible) and the size ease IS the animation, opening and
    // closing. `shellShown` keeps them on screen through the closing shrink.
    readonly property bool shellShown: root.isOpen || root.closing
    property real slideOffset: root.seeded ? 0
        : (root.isOpen ? 0 : -root.popInOffset)
    property real shellOpacity: root.seeded
        ? (root.shellShown ? 1 : 0) : (root.isOpen ? 1 : 0)

    Behavior on slideOffset {
        enabled: Settings.animationsEnabled && !root.seeded
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutCubic
        }
    }
    Behavior on shellOpacity {
        enabled: Settings.animationsEnabled && !root.seeded
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutCubic
        }
    }

    // Seat of a panel on screen, as a shell offset from the surface center
    // (surface coords == screen coords: the surface spans the full width).
    // `item` is the anchor item to sit under (null = bar-centered);
    // `explicitX` is a panel-local openAt point (-1 = none).
    function seatShiftFor(item, shellW: real, explicitX: real): real {
        const scr = root.screen || (root.anchorWindow ? root.anchorWindow.screen : null);
        const monW = scr ? scr.width : 1920;
        const win = root.anchorWindow;
        const winW = win ? win.width : monW;

        // The bar panel is screen-centered, so its left edge sits here on
        // screen. Panel-local coordinates (the mapping base and openAt x)
        // convert to screen coords through this offset — clamping raw
        // panel-local x against monW would let the panel slide one margin
        // width off the right edge when the bar floats.
        const screenX = (monW - winW) / 2;

        // Clamp by the SHELL width (the visible panel), NOT the surface
        // width: the surface is the full screen while the shell can be 320px,
        // and clamping by the surface would pin right-tray panels hundreds of
        // px left of their icon. The transparent margin may hang past the
        // screen edge — it is transparent and click-through (mask).
        const w = Math.max(shellW, 1);
        const minX = root.edgeMargin + w / 2;
        const maxX = monW - root.edgeMargin - w / 2;

        // Horizontal: center on the anchor item; an explicit openAt(x);
        // otherwise the SCREEN's center — which equals the bar's center, the
        // panel being centered.
        let centerX = monW / 2;
        // Map through the SURFACE contentItem, not the mapping base: the bar's
        // surface is always full-width while the pill (contentBase) is inset by
        // `barSideMargin` when floating, so base-local x is `barSideMargin` px
        // right of the screen x. Mapping base-local coords directly put every
        // tray panel that far LEFT of its icon in floating mode.
        const surface = win ? win.contentItem : null;
        const base = root.anchorContentItem ? root.anchorContentItem : surface;
        if (item && surface) {
            const local = item.mapToItem(surface, 0, 0);
            centerX = screenX + local.x + item.width / 2;
        } else if (explicitX >= 0 && surface && base) {
            centerX = screenX + base.mapToItem(surface, explicitX, 0).x;
        }

        return Math.max(minX, Math.min(centerX, maxX)) - monW / 2;
    }

    // Seat the shell once, before mapping. Values land instantly — animated
    // position is the host's job (shell glide); never move the surface.
    function updateSeat() {
        root.shellShiftX = root.seatShiftFor(root.anchorItem, Math.max(root.settledWidth, root.contentWidth, 1), root.anchorCenterX);
    }

    function open() {
        // Plain opens always center: forget any previous openAt(x) so IPC
        // toggles and tray clicks never reopen at a stale click point.
        root.anchorCenterX = -1;
        openInternal();
    }

    // Open centered at panel-local x (clamped on screen by seatShiftFor).
    // Used by the bar's right-click area, whose click x is pill-local (=
    // panel-local at rest).
    function openAt(x: real) {
        root.anchorCenterX = x;
        openInternal();
    }

    function openInternal() {
        // Already open: leave the mapped surface alone. Re-running the
        // sequence (settled sizes reset + re-measure) on every call makes
        // rapid callers (OSD volume ticks while holding the key) pulse the
        // shell size through its height/width Behaviors = flicker, and
        // re-touches a mapped layer surface for nothing. Closing fades
        // (isOpen false, still visible) still fall through and reopen.
        if (root.isOpen && root.visible)
            return;
        // Reopening during the closing shrink: keep the CURRENT size and grow
        // from there, instead of snapping back down to the seed first.
        const reopen = root.closing;
        root.armed = true;
        root.closing = false;
        closeTimer.stop();
        root.snapshotSeed();
        // Size the surface, then MAP the window before measuring. A hidden
        // window is not polished by Qt, so `contentHeight` (and the implicit
        // sizes behind it) can be stale on the first open — which made the panel
        // take its real height only after being opened once. Map first, let the
        // next event-loop tick lay the content out, then set the true height
        // while the shell is still transparent (isOpen false -> Behavior
        // disabled -> the set is instant), and finally fade in.
        root.windowHeight = root.panelMaxHeight;
        if (!reopen) {
            root.settledHeight = root.seeded ? root.seedH : 0;
            root.settledWidth = root.seeded ? root.seedW : 0;
        }
        // First frame on the seed's corners (instant: isOpen still false), so
        // the grow-out starts on the pill's exact shape.
        root.shellRadius = root.seeded && root.seedRadius >= 0
            ? root.seedRadius : root.radius;
        root.updateSeat();
        Qt.callLater(() => {
            if (root.seeded) {
                // Arm the Behaviors first, then hand them the measured size:
                // that assignment IS the grow-out animation.
                root.isOpen = true;
                root.settledHeight = root.contentHeight;
                root.settledWidth = root.contentWidth;
                root.shellRadius = root.radius;
            } else {
                // Normal popup: size lands while still closed (instant), then
                // the fade-in is the animation. Keep this order.
                root.settledHeight = root.contentHeight;
                root.settledWidth = root.contentWidth;
                root.isOpen = true;
                root.shellRadius = root.radius;
            }
        });
    }

    // Freeze the seed rect for this open. Derived popups supply it as the
    // island pill's geometry; the value itself is computed at open time because
    // the pill can move (screen/floating change) between opens.
    function snapshotSeed() {
        const w = root.openSeedWidth;
        const h = root.openSeedHeight;
        const r = root.openSeedRadius;
        root.seedWidth = w >= 0 ? w : -1;
        root.seedHeight = h >= 0 ? h : -1;
        // Radius alone (no size) is a valid seed: round the corners while the
        // shell still has the seed's size, nothing to measure.
        root.seedRadius = r >= 0 ? r : -1;
    }

    // Focus sink for close() — must stay a plain Item.
    //
    // Wayland text-input bookkeeping (Qt 6.12 qtbase plugin): the plugin only
    // clears its "focused surface" via disableSurface(), and that only runs
    // while the window still maps its wl_surface and still owns keyboard
    // focus. Hiding straight from a focused text field skipped it (the surface
    // died first), so the dead surface stayed registered and the NEXT popup
    // open logged "Trying to enable <surface> but <surface> has focus".
    //
    // Parking focus on this plain Item is necessary but NOT sufficient:
    // QWaylandInputContext::setFocusObject() only enables/disables when the
    // focus WINDOW changed, and ours does not (the popup surface keeps
    // keyboard focus until `isOpen` flips). The disable branch lives in
    // QWaylandInputContext::update(), so close() pokes it explicitly with
    // Qt.inputMethod.update(). A plain Item accepts no input methods, so that
    // update() sees `!inputMethodAccepted()` and really calls disableSurface()
    // before the surface goes away. Without the explicit update the stale
    // m_focusedSurface survives even the compositor's later leave event
    // (QWaylandTextInputv3::leave() does not clear it), so every subsequent
    // open warns again. PopupHost re-runs content.focusFirst() on every open,
    // so panel fields regain focus as usual.
    Item {
        id: inputSink
    }

    function close() {
        if (!isOpen)
            return;
        // Seeded popups first shrink back into their seed rect (opaque), then
        // unmask. The size ease is the whole close animation; see closeTimer.
        if (root.seeded) {
            root.closing = true;
            root.settledWidth = root.seedW;
            root.settledHeight = root.seedH;
        }
        isOpen = false;
        closeTimer.start();
    }

    function toggle() {
        if (isOpen)
            close();
        else
            open();
    }

    // Request one real frame from the backing QQuickWindow.
    //
    // `root` is a quickshell ProxyWindowBase, NOT a QQuickWindow: it has no
    // `update()`, so the old `root.update()` here was a QML TypeError that
    // never repainted anything. The supported way to force a frame is
    // `updatesEnabled`: its setter calls QQuickWindow::update() when re-enabled
    // ("render a frame to recover", see quickshell's ProxyWindowBase).
    function forceFrame(): void {
        if (!root.updatesEnabled)
            return;
        root.updatesEnabled = false;
        root.updatesEnabled = true;
    }

    Timer {
        id: closeTimer
        // Seeded popups finish on their shrink ease (260 ms); normal ones keep
        // the fade's 320 ms.
        interval: Settings.animationsEnabled ? (root.seeded ? 260 : 320) : 0
        // The surface is NEVER unmapped (see `visible: root.armed` above):
        // closing only fades the shell out and shrinks the input region. Consumers that
        // used to watch `visible` for their "fully closed" reset hook this
        // signal instead.
        onTriggered: {
            root.closing = false;
            root.closeSettled();
            // The blur region is cleared at close START (see
            // BackgroundEffect.blurRegion below), so the shrink/fade frames
            // committed that. What is left is the final FULLY TRANSPARENT
            // buffer: commit it now and once more a frame later, or the
            // compositor can keep the last visible frame of the closing shell
            // on screen.
            root.forceFrame();
            settleFrame.restart();
        }
    }

    // Second forced repaint shortly after the close settles (see closeTimer).
    Timer {
        id: settleFrame
        interval: 32
        onTriggered: root.forceFrame()
    }

    function suspendGrab(suspended: bool) {
        root.grabSuspended = suspended;
    }

    // The only grab helper is Hyprland's, loaded by STRING URL so a niri
    // session never compiles `Quickshell.Hyprland` (a static import would pull
    // the plugin into both sessions). Empty source on niri: no helper object
    // at all — niri dismissal is the exclusive keyboard focus + `mask` drop +
    // `outsideCatcher` below.
    Loader {
        id: grabLoader

        source: Session.isNiri ? "" : "PopupGrabHyprland.qml"
        onLoaded: {
            // Bracket access: Loader.item is typed QObject, so the grab
            // helper's own property names are invisible to the type checker.
            item["window"] = Qt.binding(() => root);
            item["active"] = Qt.binding(() => root.grabbing);
            item["cleared"].connect(root.close);
        }
    }

    // Limit input to the panel itself so the transparent elevation margin is
    // click-through instead of an invisible dead zone around the popup. niri
    // has no grab-cleared signal, so while its popup is open the mask is
    // dropped and `outsideCatcher` below takes every click the panel itself
    // did not consume (see its comment). A suspended grab (tray menu open)
    // restores the shell mask: the menu's own popup grab takes those clicks.
    //
    // While CLOSED the mask is empty: the surface stays mapped but must not
    // swallow clicks anywhere (bar, desktop, fullscreen windows).
    mask: (!root.isOpen || root.frozenOut) ? emptyMask : ((Session.isNiri && root.grabbing) ? null : shellMask)

    Region {
        id: shellMask
        item: shell
    }

    Region {
        id: emptyMask
        width: 0
        height: 0
    }

    // niri click-outside catcher: `z: -1` puts it under `shell`, so only clicks
    // OUTSIDE the panel (transparent frame, area below it) reach here — the
    // same net effect as a Hyprland grab clear. Clicks on the panel itself,
    // including its blank background, are swallowed by the sink inside `shell`
    // (see `shellClickSink`), which is what keeps a click on empty panel space
    // from closing it. Complements the surface's exclusive keyboard focus, so
    // Esc and typing still work while it is up.
    MouseArea {
        z: -1
        anchors.fill: parent
        visible: Session.isNiri && root.grabbing
        enabled: visible
        // Any button dismisses, not just left: a right/middle click outside is
        // still a click outside (Hyprland's grab clears on all of them).
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: root.close()
    }

    // Drop shadow, shared by every popup. `RectangularShadow` is the documented
    // tool for round-rectangle shadows (quickshell FAQ "Add a drop-shadow";
    // same pattern as end-4's StyledRectangularShadow): a single item with the
    // shell's geometry draws the blurred shadow itself — no silhouette rect,
    // no source texture, nothing to misalign. Softness, spread and offset are
    // the shared Settings values (offset 0 = equal on every side). Follows the
    // shell's height/offset/opacity bindings, so open/close fades and height
    // eases carry the shadow along. The input `mask` still targets
    // the shell only, so the halo is click-through. `cached` stays false
    // (default): the shell height animates, and the docs recommend against
    // caching animated effects.
    RectangularShadow {
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.shellTopMargin
        }
        // Shadow at opacity 0 is invisible anyway; hiding the item lets Qt
        // drop its layer texture instead of keeping a blurred FBO per popup
        // surface for the whole session.
        readonly property real notchP: root.notchCapable ? root.notchProgress : 0
        // A rounded rect cannot express the notch's CONCAVE top fillets (see
        // NotchShadow below), so this shadow only owns the ordinary rounded
        // shell; the shape shadow takes over for the whole notch morph.
        visible: Settings.shadowsEnabled && root.shellOpacity > 0.001
            && !root.frozenOut && notchP <= 0.001
        // Same geometry as ever; only the top corners follow the notch so the
        // shadow does not stay rounded behind the squared top edge.
        width: shell.width
        height: shell.height
        opacity: root.shellOpacity
        transform: Translate {
            x: root.shellShiftX
            y: root.slideOffset
        }
        radius: root.radius
        topLeftRadius: root.radius * (1 - notchP)
        topRightRadius: root.radius * (1 - notchP)
        blur: Settings.shadowSoftness
        spread: Settings.shadowSpread
        offset: Qt.vector2d(Settings.shadowOffsetX, Settings.shadowOffsetY)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    // Notch-aware shadow (island shell only). While the island is attached to
    // the screen edge its top corners are concave fillets; NotchShadow blurs
    // the exact same outline path the notchShell fills, so the halo follows the
    // attach shape instead of a floating panel's rounded corners. At progress 0
    // both silhouettes are the ordinary rounded shell, so the handover is
    // seamless.
    NotchShadow {
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.shellTopMargin
        }
        visible: Settings.shadowsEnabled && root.shellOpacity > 0.001
            && !root.frozenOut && root.notchCapable && root.notchProgress > 0.001
        width: shell.width
        height: shell.height
        opacity: root.shellOpacity
        transform: Translate {
            x: root.shellShiftX
            y: root.slideOffset
        }
        radius: root.shellRadius
        notchRadius: root.notchRadius
        notchProgress: root.notchProgress
        blur: Settings.shadowSoftness
        spread: Settings.shadowSpread
        offset: Qt.vector2d(Settings.shadowOffsetX, Settings.shadowOffsetY)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    // Notch-shaped shell background (island only; see notchCapable). Draws the
    // exact same outline as the resting island pill, so a panel opened inside
    // the island keeps the attach shape — including when the island has a gap
    // (progress 0 = plain rounded panel). Sits behind the shell, which keeps its
    // geometry/clipping/content but drops its own fill and border while this is
    // drawing (compositing both translucent fills would darken the island).
    Shape {
        id: notchShell
        visible: root.notchDrawn && root.shellOpacity > 0.001 && !root.frozenOut
        opacity: root.shellOpacity
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.shellTopMargin
        }
        // Wider/taller than the body: the top overhang plus centred-stroke
        // headroom. Centered on the same axis as the shell.
        width: shell.width + 2 * (root.notchRadius + 4)
        height: shell.height + (root.notchRadius + 4)
        transform: Translate {
            x: root.shellShiftX
            y: root.slideOffset
        }
        preferredRendererType: Shape.CurveRenderer

        readonly property real ox: root.notchRadius + 4
        readonly property real w: Math.max(0.001, shell.width)
        readonly property real h: Math.max(0.001, shell.height)
        // Rectangle clamps a radius to half the smaller side; mirror that so a
        // short/narrow panel cannot turn its bottom corners inside out.
        readonly property real r: Math.max(0.001,
            Math.min(root.shellRadius, shell.width / 2, shell.height / 2))
        readonly property real cornerH: r
            - root.notchProgress * (r - root.notchRadius)
        readonly property real cornerK: cornerH * 0.5523
        readonly property real cornerS: -1 + 2 * root.notchProgress
        readonly property real cornerL: r
            - root.notchProgress * (r + root.notchRadius)
        readonly property real cornerR: w - r
            + root.notchProgress * (r + root.notchRadius)

        // Fill only; the border is stroked by the paths below so the top edge
        // can be dropped while the island is attached.
        ShapePath {
            fillColor: Settings.surface(root.contentColor)
            strokeWidth: 0

            startX: notchShell.ox + notchShell.cornerL
            startY: 0
            PathLine {
                x: notchShell.ox + notchShell.cornerR
                y: 0
            }
            PathCubic {
                x: notchShell.ox + notchShell.w
                y: notchShell.cornerH
                control1X: notchShell.ox + notchShell.cornerR
                    - notchShell.cornerS * notchShell.cornerK
                control1Y: 0
                control2X: notchShell.ox + notchShell.w
                control2Y: notchShell.cornerH - notchShell.cornerK
            }
            PathLine {
                x: notchShell.ox + notchShell.w
                y: notchShell.h - notchShell.r
            }
            PathArc {
                x: notchShell.ox + notchShell.w - notchShell.r
                y: notchShell.h
                radiusX: notchShell.r
                radiusY: notchShell.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: notchShell.ox + notchShell.r
                y: notchShell.h
            }
            PathArc {
                x: notchShell.ox
                y: notchShell.h - notchShell.r
                radiusX: notchShell.r
                radiusY: notchShell.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: notchShell.ox
                y: notchShell.cornerH
            }
            PathCubic {
                x: notchShell.ox + notchShell.cornerL
                y: 0
                control1X: notchShell.ox
                control1Y: notchShell.cornerH - notchShell.cornerK
                control2X: notchShell.ox + notchShell.cornerL
                    + notchShell.cornerS * notchShell.cornerK
                control2Y: 0
            }
        }

        // Perimeter border, without the top edge.
        ShapePath {
            fillColor: "transparent"
            strokeColor: root.contentBorderColor
            strokeWidth: root.contentBorderWidth

            startX: notchShell.ox + notchShell.cornerR
            startY: 0
            PathCubic {
                x: notchShell.ox + notchShell.w
                y: notchShell.cornerH
                control1X: notchShell.ox + notchShell.cornerR
                    - notchShell.cornerS * notchShell.cornerK
                control1Y: 0
                control2X: notchShell.ox + notchShell.w
                control2Y: notchShell.cornerH - notchShell.cornerK
            }
            PathLine {
                x: notchShell.ox + notchShell.w
                y: notchShell.h - notchShell.r
            }
            PathArc {
                x: notchShell.ox + notchShell.w - notchShell.r
                y: notchShell.h
                radiusX: notchShell.r
                radiusY: notchShell.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: notchShell.ox + notchShell.r
                y: notchShell.h
            }
            PathArc {
                x: notchShell.ox
                y: notchShell.h - notchShell.r
                radiusX: notchShell.r
                radiusY: notchShell.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: notchShell.ox
                y: notchShell.cornerH
            }
            PathCubic {
                x: notchShell.ox + notchShell.cornerL
                y: 0
                control1X: notchShell.ox
                control1Y: notchShell.cornerH - notchShell.cornerK
                control2X: notchShell.ox + notchShell.cornerL
                    + notchShell.cornerS * notchShell.cornerK
                control2Y: 0
            }
        }

        // Top edge border: present for a floating island (gap > 0) and faded
        // out as the island attaches to the screen edge.
        ShapePath {
            fillColor: "transparent"
            strokeWidth: root.contentBorderWidth
            strokeColor: Qt.rgba(root.contentBorderColor.r,
                root.contentBorderColor.g, root.contentBorderColor.b,
                root.contentBorderColor.a * (1 - root.notchProgress))

            startX: notchShell.ox + notchShell.cornerL
            startY: 0
            PathLine {
                x: notchShell.ox + notchShell.cornerR
                y: 0
            }
        }
    }

    Rectangle {
        id: shell

        // Hidden while the zone-select overlay is frozen (see frozenOut): the
        // frozen frame already shows this panel.
        visible: !root.frozenOut

        // Centered, not stretched: the shell is `settledWidth` wide inside a
        // full-screen-width surface, so the panel stays symmetric around the
        // seat while width/height ease.
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.shellTopMargin
        }
        width: root.settledWidth
        height: root.settledHeight
        opacity: root.shellOpacity
        transform: Translate {
            x: root.shellShiftX
            y: root.slideOffset
        }
        // The notch Shape draws the fill and border when notchCapable; this
        // Rectangle then only carries geometry, clipping and content.
        color: root.notchDrawn ? "transparent"
            : Settings.surface(root.contentColor)
        // Animated corner radius: a seeded open starts on the seed's radius and
        // eases to the panel's, so the pill's round corners relax into the
        // panel's shape instead of snapping.
        radius: root.shellRadius
        border.width: root.notchDrawn ? 0 : root.contentBorderWidth
        border.color: root.contentBorderColor

        // Swallow clicks on the panel's own area (background, padding, empty
        // space between rows). Declared FIRST so it sits under every content
        // item: anything that handles its own clicks still wins, anything that
        // does not is consumed here instead of reaching the close-on-outside
        // catcher below the shell. Without it a click on blank panel space fell
        // through to the catcher and dismissed the panel.
        MouseArea {
            id: shellClickSink
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        }

        // Clip so content cannot spill past the rounded panel while the height
        // eases. Safe here because the shell is inset `elevationMargin` from the
        // surface on every side, so its AA edge never lands on the last surface
        // pixel column (the #589 stale-line case). The security dropdown in the
        // editor stays inside the editor's own height, so clipping is harmless.
        clip: true

        // Height changes (device/network list, editor swap) are animated instead
        // of snapping. The layer surface is a fixed tall size for the whole open
        // (sized once in open()), so only this inner shell animates — never a
        // surface reconfigure. Animation is disabled while closed so open() can
        // set the initial height instantly; a seeded popup keeps it enabled
        // through its closing shrink (that ease IS the close animation).
        Behavior on height {
            enabled: (root.isOpen || root.closing) && Settings.animationsEnabled
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        // Width changes (content swap between panels of different widths)
        // ease the same way. Disabled while closed so open() lands instantly.
        Behavior on width {
            enabled: (root.isOpen || root.closing) && Settings.animationsEnabled
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        focus: true
        Keys.onEscapePressed: root.close()
    }

    // Region geometry follows an item's x/y/width/height, but the shell is
    // seated and glided with a Translate (the surface never moves). Mirror the
    // shell's final scene rect in a plain item so every glide/slide tick
    // rebuilds the blur region instead of leaving it at the previous seat.
    // The 2 px inset compensates for Region's integer rects (mapToScene
    // truncation + ceil size) and its coarse corner rounding, which otherwise
    // left a stair-stepped halo outside the panel's anti-aliased edge; the
    // radius shrinks by the same amount so the corners stay concentric.
    Item {
        id: blurProbe
        readonly property int inset: 2
        // Notch overhang (island shell only): the top edge widens each side.
        readonly property real overhang: root.notchCapable
            ? root.notchRadius * root.notchProgress : 0
        x: shell.x + root.shellShiftX + inset
        y: shell.y + root.slideOffset + inset
        width: Math.max(0, shell.width - inset * 2)
        height: Math.max(0, shell.height - inset * 2)
    }

    // Placeholder region for the CLOSED state: one pixel in the screen's
    // bottom-left corner, invisible, and far away from every popup.
    //
    // It exists because clearing the region to null cannot be trusted: the
    // compositor applies a blur-region change on the surface's next commit, and
    // a clear sent once the close has settled is frequently never committed
    // (the compositor then paints its stale blurred region over the surface's
    // area forever). Requesting a harmless 1px region while the close animation
    // is still producing frames gives the same result as a clear but survives a
    // dropped request: at worst the blur left on screen is that 1 pixel.
    Region {
        id: closedBlurRegion
        x: 0
        y: Math.max(0, root.height - 1)
        width: 1
        height: 1
    }

    Region {
        id: blurRegion
        item: blurProbe
        readonly property real notchP: root.notchCapable ? root.notchProgress : 0
        readonly property int baseRadius: Math.max(0,
            Math.round(root.radius) - blurProbe.inset)
        radius: baseRadius
        // Notch mode squares the shell's top corners; the blur must follow, or
        // the see-through corners show a sharp (unblurred) background and look
        // more opaque than the rest of the island.
        topLeftRadius: Math.round(baseRadius * (1 - notchP))
        topRightRadius: Math.round(baseRadius * (1 - notchP))

        // Cover the concave overhang (outside the body rect) with a short
        // strip as tall as the fillet, inset like the body.
        //
        // These are ABSOLUTE window coordinates, not offsets from the parent
        // region: a child Region is built on its own (PendingRegion::build uses
        // its x/y as-is) and united into the parent. The old `x: -pad` /
        // `x: blurProbe.width` therefore placed the right-hand strip at
        // x = blurProbe.width (216 on the resting island) — a stray blurred
        // rectangle far to the LEFT of the island — and the left one off-screen.
        Region {
            readonly property int pad: blurProbe.inset + Math.round(blurProbe.overhang)
            x: Math.round(blurProbe.x) - pad
            y: Math.round(blurProbe.y) - blurProbe.inset
            width: pad
            height: Math.max(0, Math.round(blurProbe.overhang))
        }
        Region {
            readonly property int pad: blurProbe.inset + Math.round(blurProbe.overhang)
            x: Math.round(blurProbe.x + blurProbe.width)
            y: Math.round(blurProbe.y) - blurProbe.inset
            width: pad
            height: Math.max(0, Math.round(blurProbe.overhang))
        }
    }

    // Background blur behind the visible panel (ext-background-effect-v1), on
    // the SAME switch as the compositor's window blur.
    //
    // It follows `isOpen` and nothing else: the moment the popup starts closing
    // (never `closing`) it swaps to `closedBlurRegion` while the shrink/fade is
    // still producing frames. Do NOT gate it on `closing` and do NOT clear it
    // to null at the end: that left the stale region on screen (the island's
    // blur painted over the resting bar as a blank, clock-less island) whenever
    // the final commit lost the race.
    BackgroundEffect.blurRegion: (Settings.shellBlur && !root.frozenOut)
        ? (root.isOpen ? blurRegion : closedBlurRegion)
        : null
}
