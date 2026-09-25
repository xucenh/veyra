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

    property real gap: 10
    property real edgeMargin: 6
    property real radius: 18
    property real popInOffset: gap

    property bool focusGrab: true
    property bool isOpen: false

    property color contentColor: Colors.surface_container
    property color contentBorderColor: Qt.rgba(
        Colors.outline_variant.r, Colors.outline_variant.g,
        Colors.outline_variant.b, 0.4)
    property real contentBorderWidth: 1

    property real contentWidth: 0
    property real contentHeight: 0

    visible: false

    implicitWidth: root.contentWidth

    // Window height is decoupled from the animated shell. Resizing the backing
    // layer-shell surface every animation frame is expensive and drops frames.
    // Instead the window grows immediately (the shell just animates inside a
    // larger, transparent surface, so nothing is ever clipped) and only shrinks
    // once the shell has finished collapsing, as a single resize.
    property real windowHeight: 0
    implicitHeight: Math.max(root.windowHeight, 1)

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

    property real shellHeight: root.isOpen ? root.contentHeight : 0
    property real slideOffset: root.isOpen ? 0 : -root.popInOffset

    Behavior on shellHeight {
        NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
    }
    Behavior on slideOffset {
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

        const centerX = local.x + root.anchorItem.width / 2;
        const minX = root.edgeMargin + root.width / 2;
        const maxX = monW - root.edgeMargin - root.width / 2;

        root.anchor.rect.x = Math.round(Math.max(minX, Math.min(centerX, maxX))) | 0;
        root.anchor.rect.y = Math.round(local.y + root.anchorItem.height + root.gap) | 0;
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

    Rectangle {
        id: shell

        clip: true
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
        }
        height: root.shellHeight
        transform: Translate { y: root.slideOffset }
        color: root.contentColor
        radius: root.radius
        border.width: root.contentBorderWidth
        border.color: root.contentBorderColor

        focus: true
        Keys.onEscapePressed: root.close()
    }
}
