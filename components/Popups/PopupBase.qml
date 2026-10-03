import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services

PopupWindow {
    id: root

    color: "transparent"

    default property alias content: shell.data

    property var anchorWindow: null
    property var anchorItem: null

    property int barHeight: 36

    // Distance from the bar to every popup. Single source of truth so all
    // panels share the same offset; do NOT redeclare this in derived popups.
    property real barGap: 5
    property real edgeMargin: 0
    property real radius: 32
    property real popInOffset: barGap

    // Transparent margin between the visible panel and the window surface edge.
    // The rounded panel must NOT touch the surface boundary: when it does, the
    // antialiased edge lands on the last pixel column and the compositor's
    // damage tracking leaves a stale 1px vertical line until the window hides.
    // Inset the shell and let the window be `elevationMargin` larger on all
    // sides (also gives headroom for a future drop shadow).
    property real elevationMargin: 8

    property bool focusGrab: true
    property bool isOpen: false

    property color contentColor: Colors.surface
    property color contentBorderColor: Qt.rgba(Colors.outline_variant.r, Colors.outline_variant.g, Colors.outline_variant.b, 0.4)
    property real contentBorderWidth: 0

    property real contentWidth: 0
    property real contentHeight: 0

    visible: false

    implicitWidth: root.contentWidth + root.elevationMargin * 2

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

    Component.onCompleted: {
        root.settledHeight = root.contentHeight;
        root.windowHeight = root.panelMaxHeight;
    }

    onContentHeightChanged: root.settledHeight = root.contentHeight

    // Open/close animates only a `Translate` and a fade. The surface is already
    // a fixed tall size (see above), so opening never resizes the window.
    property real slideOffset: root.isOpen ? 0 : -root.popInOffset
    property real shellOpacity: root.isOpen ? 1 : 0

    Behavior on slideOffset {
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutCubic
        }
    }
    Behavior on shellOpacity {
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutCubic
        }
    }

    anchor.window: root.anchorWindow
    anchor.edges: Edges.Top
    anchor.gravity: Edges.Bottom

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

        const m = root.elevationMargin;
        const barH = win.height;
        const minX = root.edgeMargin + root.width / 2;
        const maxX = monW - root.edgeMargin - root.width / 2;

        // Horizontal: center on the anchor item, or the whole screen when no
        // item was given (e.g. the control center on empty bar space).
        let centerX = monW / 2;
        if (root.anchorItem) {
            const local = root.anchorItem.mapToItem(win.contentItem, 0, 0);
            centerX = local.x + root.anchorItem.width / 2;
        }

        // Vertical: measure from the bar's bottom edge, NOT the item's, so
        // every popup sits the same `barGap` below the bar (bar items have
        // different heights). The window includes a transparent
        // `elevationMargin` frame around the panel, so subtract it: the panel's
        // top edge (not the surface's) must sit `barGap` below the bar.
        root.anchor.rect.x = Math.round(Math.max(minX, Math.min(centerX, maxX))) | 0;
        root.anchor.rect.y = Math.round(barH + root.barGap - m) | 0;
    }

    function open() {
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
        visible = true;
        Qt.callLater(() => {
            root.settledHeight = root.contentHeight;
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

    HyprlandFocusGrab {
        active: root.isOpen && root.focusGrab
        windows: [root]
        onCleared: root.close()
    }

    // Limit input to the panel itself so the transparent elevation margin is
    // click-through instead of an invisible dead zone around the popup.
    mask: Region {
        item: shell
    }

    Rectangle {
        id: shell

        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: root.elevationMargin
        }
        height: root.settledHeight
        opacity: root.shellOpacity
        transform: Translate {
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
            enabled: root.isOpen
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        focus: true
        Keys.onEscapePressed: root.close()
    }
}
