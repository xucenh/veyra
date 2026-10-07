import QtQuick
import Quickshell
import Quickshell.Hyprland
import QtQuick.Effects
import qs.services

PopupWindow {
    id: root

    color: "transparent"

    default property alias content: shell.data

    property var anchorWindow: null
    property var anchorItem: null

    // Mapping base for anchor items. The bar content lives in BarPopup (a raw
    // PopupWindow covering the panel exactly) while anchor.window stays the
    // PanelWindow — so anchor items must map against the popup's contentItem,
    // whose coordinates equal panel-local ones. Null falls back to the
    // anchor window's own contentItem.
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
    // edges. The clamp in updateAnchorRect enforces it, so edge trays (e.g.
    // battery) never let their panel touch or cross the screen edge.
    property real edgeMargin: 8
    property real radius: 32
    property real popInOffset: barGap

    // Transparent margin between the visible panel and the window surface edge.
    // The rounded panel must NOT touch the surface boundary: when it does, the
    // antialiased edge lands on the last pixel column and the compositor's
    // damage tracking leaves a stale 1px vertical line until the window hides.
    // Inset the shell and let the window be `elevationMargin` larger on all
    // sides. The margin also hosts the drop shadow: blur (24px) + cast offset
    // (10, 12) reach ~36px past the shell, so the frame must clear that.
    // Anchor math (`updateAnchorRect`), implicit sizes and the shell anchors
    // below all derive from this one value, so growing it moves nothing.
    property real elevationMargin: 40

    property bool focusGrab: true
    // Suspends the focus grab without closing (tray menus focus their own
    // window while open). Set via suspendGrab(), never by assigning
    // focusGrab — content inside a shared host must not touch the grab.
    property bool grabSuspended: false
    property bool isOpen: false

    property color contentColor: Colors.surface
    property color contentBorderColor: Qt.rgba(Colors.outline_variant.r, Colors.outline_variant.g, Colors.outline_variant.b, 0.4)
    property real contentBorderWidth: 0

    property real contentWidth: 0
    property real contentHeight: 0

    visible: false

    implicitWidth: root.settledWidth + root.elevationMargin * 2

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
    implicitHeight: Math.max(root.windowHeight + root.elevationMargin * 2, 1)

    // Visible shell height. The shell binds to this, and its `Behavior on
    // height` smooths every change, so list add/remove and view swaps ease in
    // together with no debounce delay.
    property real settledHeight: 0

    // Visible shell width, the exact mirror of settledHeight: content swaps
    // (launcher 520 <-> clipboard 640) ease the shell wider/narrower instead
    // of snapping. The shell is horizontally centered (see below), so the
    // surface stays symmetric around the anchor while the width eases.
    property real settledWidth: 0

    Component.onCompleted: {
        root.settledHeight = root.contentHeight;
        root.settledWidth = root.contentWidth;
        root.windowHeight = root.panelMaxHeight;
    }

    onContentHeightChanged: root.settledHeight = root.contentHeight
    onContentWidthChanged: root.settledWidth = root.contentWidth

    // Anchor seat (window-local). updateAnchorRect writes the target here and
    // the handlers push it into anchor.rect. Values land instantly — animated
    // position is done QML-side (shellShiftX below), because pushing rect
    // every frame makes the compositor reposition the surface every frame
    // (laggy); a texture transform is free.
    property real seatX: 0
    property real seatY: 0

    onSeatXChanged: root.anchor.rect.x = Math.round(root.seatX)
    onSeatYChanged: root.anchor.rect.y = Math.round(root.seatY)

    // Horizontal offset of the shell (and its shadow) from the surface
    // center. The shared host glides the shell with this instead of moving
    // the surface, so cross-anchor swaps animate entirely in the scenegraph.
    // Standalone popups leave it at 0.
    property real shellShiftX: 0

    // Open/close animates only a `Translate` and a fade. The surface is already
    // a fixed tall size (see above), so opening never resizes the window.
    property real slideOffset: root.isOpen ? 0 : -root.popInOffset
    property real shellOpacity: root.isOpen ? 1 : 0

    Behavior on slideOffset {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutCubic
        }
    }
    Behavior on shellOpacity {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutCubic
        }
    }

    anchor.window: root.anchorWindow
    anchor.edges: Edges.Top
    anchor.gravity: Edges.Bottom
    // Never let quickshell move the surface: the shared host's surface is a
    // fixed 880px and the default Slide adjustment would drag it (and the
    // centered shell with it) whenever the transparent margin hangs past a
    // screen edge — right-tray panels landed left of their icon. Our own
    // shell-width clamp in updateAnchorRect already keeps the visible panel
    // on screen; the margin may hang off harmlessly (transparent +
    // click-through). Tray *menus* keep their own Flip adjustment (theirs).
    anchor.adjustment: PopupAdjustment.None

    Connections {
        target: root.anchor
        function onAnchoring() {
            root.updateAnchorRect();
        }
    }

    function updateAnchorRect() {
        if (!root.anchorWindow)
            return;

        const win = root.anchorWindow;
        const scr = win.screen;
        const monW = scr ? scr.width : Screen.width;
        const winW = win.width;

        const base = root.anchorContentItem ? root.anchorContentItem : win.contentItem;
        if (!base)
            return;

        const m = root.elevationMargin;
        const barH = win.height;

        // anchor.rect lives in the anchor WINDOW's coordinates, not the
        // screen's (the item path below maps into the mapping base, which is
        // panel-local: either win.contentItem or the exact-cover BarPopup). The
        // window itself can be inset from the screen edges (floating bar
        // margins), so the on-screen clamp must subtract the window's screen
        // offset — clamping raw window-local x against monW lets the panel
        // slide one margin width off the right edge.
        //
        // Clamp by the SHELL width (the visible panel), NOT the surface
        // width: the shared host's surface is a fixed 880px while its shell
        // can be 320px, and clamping by the surface pins right-tray panels
        // hundreds of px left of their icon. The transparent margin may hang
        // past the screen edge — it is transparent and click-through (mask).
        // max() covers the swap ease (settled lags) and the pre-measure open
        // (settled is still 0, content already reads the new panel).
        const screenX = (monW - winW) / 2;
        const shellW = Math.max(root.settledWidth, root.contentWidth, 1);
        const minX = root.edgeMargin + shellW / 2 - screenX;
        const maxX = monW - root.edgeMargin - shellW / 2 - screenX;

        // Horizontal: center on the anchor item; an explicit openAt(x);
        // otherwise the BAR's center (winW / 2) — never the screen center,
        // which in window coordinates sits one margin right of the bar.
        let centerX = winW / 2;
        if (root.anchorItem) {
            const local = root.anchorItem.mapToItem(base, 0, 0);
            centerX = local.x + root.anchorItem.width / 2;
        } else if (root.anchorCenterX >= 0) {
            centerX = root.anchorCenterX;
        }

        // Vertical: measure from the bar's bottom edge, NOT the item's, so
        // every popup sits the same `barGap` below the bar (bar items have
        // different heights). The window includes a transparent
        // `elevationMargin` frame around the panel, so subtract it: the panel's
        // top edge (not the surface's) must sit `barGap` below the bar.
        // Write the seat (lands instantly); the onSeatX/YChanged handlers push
        // it into anchor.rect. Animated position is the host's job (shell
        // glide, see shellShiftX) — never animate the rect itself.
        root.seatX = Math.max(minX, Math.min(centerX, maxX));
        root.seatY = barH + root.barGap - m;
    }

    function open() {
        // Plain opens always center: forget any previous openAt(x) so IPC
        // toggles and tray clicks never reopen at a stale click point.
        root.anchorCenterX = -1;
        openInternal();
    }

    // Open centered at window-local x (clamped on screen by
    // updateAnchorRect). Used by the bar's right-click area, whose click x is
    // already window-local because the background fills the window.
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
        closeTimer.stop();
        // Size the surface, then MAP the window before measuring. A hidden
        // window is not polished by Qt, so `contentHeight` (and the implicit
        // sizes behind it) can be stale on the first open — which made the panel
        // take its real height only after being opened once. Map first, let the
        // next event-loop tick lay the content out, then set the true height
        // while the shell is still transparent (isOpen false -> Behavior
        // disabled -> the set is instant), and finally fade in.
        root.windowHeight = root.panelMaxHeight;
        root.settledHeight = 0;
        root.settledWidth = 0;
        visible = true;
        Qt.callLater(() => {
            root.settledHeight = root.contentHeight;
            root.settledWidth = root.contentWidth;
            root.isOpen = true;
        });
    }

    function close() {
        if (!isOpen)
            return;
        isOpen = false;
        closeTimer.start();
    }

    function toggle() {
        if (isOpen)
            close();
        else
            open();
    }

    Timer {
        id: closeTimer
        interval: 320
        onTriggered: root.visible = false
    }

    function suspendGrab(suspended: bool) {
        root.grabSuspended = suspended;
    }

    HyprlandFocusGrab {
        active: root.isOpen && root.focusGrab && !root.grabSuspended
        windows: [root]
        onCleared: root.close()
    }

    // Limit input to the panel itself so the transparent elevation margin is
    // click-through instead of an invisible dead zone around the popup.
    mask: Region {
        item: shell
    }

    // Drop shadow, shared by every popup. `RectangularShadow` is the documented
    // tool for round-rectangle shadows (quickshell FAQ "Add a drop-shadow";
    // same pattern as end-4's StyledRectangularShadow): a single item with the
    // shell's geometry draws the blurred shadow itself — no silhouette rect,
    // no source texture, nothing to misalign. Light comes from the top-left,
    // so the shadow is cast toward the bottom-right (`offset`). Follows the
    // shell's height/offset/opacity bindings, so open/close fades and height
    // eases carry the shadow along. The input `mask` still targets the shell
    // only, so the halo is click-through. `cached` stays false (default):
    // the shell height animates, and the docs recommend against caching
    // animated effects.
    RectangularShadow {
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.elevationMargin
        }
        visible: Settings.shadowsEnabled
        width: shell.width
        height: shell.height
        opacity: root.shellOpacity
        transform: Translate {
            x: root.shellShiftX
            y: root.slideOffset
        }
        radius: root.radius
        blur: 24
        spread: 0
        offset: Qt.vector2d(10, 12)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    Rectangle {
        id: shell

        // Centered, not stretched: the shell is `settledWidth` wide inside a
        // (possibly much wider, fixed-size) surface, so the panel stays
        // symmetric around the anchor point while width/height ease.
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.elevationMargin
        }
        width: root.settledWidth
        height: root.settledHeight
        opacity: root.shellOpacity
        transform: Translate {
            x: root.shellShiftX
            y: root.slideOffset
        }
        color: root.contentColor
        radius: root.radius
        border.width: root.contentBorderWidth
        border.color: root.contentBorderColor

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
        // set the initial height instantly.
        Behavior on height {
            enabled: (root.isOpen) && Settings.animationsEnabled
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        // Width changes (content swap between panels of different widths)
        // ease the same way. Disabled while closed so open() lands instantly.
        Behavior on width {
            enabled: (root.isOpen) && Settings.animationsEnabled
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        focus: true
        Keys.onEscapePressed: root.close()
    }
}
