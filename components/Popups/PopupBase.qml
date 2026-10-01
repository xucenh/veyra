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
    property real barGap: 10
    property real edgeMargin: 6
    property real radius: 18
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

    property color contentColor: Colors.surface_container
    property color contentBorderColor: Qt.rgba(
        Colors.outline_variant.r, Colors.outline_variant.g,
        Colors.outline_variant.b, 0.4)
    property real contentBorderWidth: 0

    property real contentWidth: 0
    property real contentHeight: 0

    visible: false

    implicitWidth: root.contentWidth + root.elevationMargin * 2

    // Resizing the layer-shell surface is expensive, so it is decoupled from
    // content changes: grow immediately (the shell just draws inside a larger,
    // transparent surface), and shrink only after the dynamic content has
    // settled (shrinkTimer), as a single resize.
    property real windowHeight: 0
    implicitHeight: Math.max(root.windowHeight + root.elevationMargin * 2, 1)

    onContentHeightChanged: {
        if (root.contentHeight > root.windowHeight) {
            shrinkTimer.stop();
            root.windowHeight = root.contentHeight;
        } else if (root.contentHeight < root.windowHeight) {
            shrinkTimer.restart();
        }
    }

    Timer {
        id: shrinkTimer
        interval: 340
        onTriggered: root.windowHeight = root.contentHeight
    }

    // Open/close is a transform + fade on a constant-size shell. Animating the
    // shell's geometry while it also clips left a stale 1px column on the right
    // edge until the window was hidden (dirty-region + AA/rounded-edge seam,
    // see quickshell issue #589). Kept the shell geometry fixed instead.
    property real slideOffset: root.isOpen ? 0 : -root.popInOffset
    property real shellOpacity: root.isOpen ? 1 : 0

    Behavior on slideOffset {
        NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
    }
    Behavior on shellOpacity {
        NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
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
        if (!root.anchorWindow || !root.anchorItem)
            return;

        const win = root.anchorWindow;
        const local = root.anchorItem.mapToItem(win.contentItem, 0, 0);
        const scr = win.screen;
        const monW = scr ? scr.width : Screen.width;

        const m = root.elevationMargin;
        const barH = win.height;
        const centerX = local.x + root.anchorItem.width / 2;
        const minX = root.edgeMargin + root.width / 2;
        const maxX = monW - root.edgeMargin - root.width / 2;

        // Horizontal: center on the anchor item. Vertical: measure from the
        // bar's bottom edge, NOT the item's, so every popup sits the same
        // `barGap` below the bar (bar items have different heights).
        // The window includes a transparent `elevationMargin` frame around the
        // panel, so subtract it: the panel's top edge (not the surface's) must
        // sit `barGap` below the bar.
        root.anchor.rect.x = Math.round(Math.max(minX, Math.min(centerX, maxX))) | 0;
        root.anchor.rect.y = Math.round(barH + root.barGap - m) | 0;
    }

    function open() {
        closeTimer.stop();
        visible = true;
        isOpen = true;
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
    mask: Region { item: shell }

    Rectangle {
        id: shell

        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: root.elevationMargin
        }
        height: root.contentHeight
        opacity: root.shellOpacity
        transform: Translate { y: root.slideOffset }
        color: root.contentColor
        radius: root.radius
        border.width: root.contentBorderWidth
        border.color: root.contentBorderColor

        focus: true
        Keys.onEscapePressed: root.close()
    }
}
