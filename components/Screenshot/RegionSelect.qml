import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services

// Fullscreen region-select overlay, one per screen. Lives in the Overlay layer
// with exclusive keyboard focus so it sits above every window and receives Esc.
//
// Behaviour: drag to draw a rectangle, release to capture (via
// Screenshot.confirmArea, in LOCAL overlay coordinates of this monitor),
// Esc or right-click to cancel.
// The area OUTSIDE the selection is dimmed with four rectangles so the chosen
// region stays at full brightness.
//
// The overlay is mapped the FIRST time a region is selected and never
// unmapped after that: a surface map/unmap cycle is what triggers the Qt 6.12
// `QPlatformScreen::screen()` crash (same rule as PopupBase/DismissCatcher).
// While idle the mask is empty (fully click-through), keyboard focus is None
// and no freeze texture is loaded. It does NOT need to be boot-mapped even
// though same-layer surfaces stack by MAP ORDER: everything that can map after
// it (PopupBase, ToastHost, DismissCatcher) is disabled while
// `Screenshot.regionActive`, so nothing can draw over the freeze or eat the
// drag regardless of stacking.
PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    // Not named `active` (PanelWindow has no such property; the old name only
    // hid that). Kept distinct so the meaning is obvious: the overlay is armed.
    readonly property bool selecting: Screenshot.regionActive

    // NO `focusable:` binding here. quickshell maps PanelWindow.focusable onto the
    // SAME wlr-layer-shell keyboard_interactivity as WlrLayershell.keyboardFocus
    // (setFocusable(true) => OnDemand), so binding both made the last write win and
    // the surface ended up OnDemand — which niri only focuses when it MAPS a surface.
    // Keeping ONLY keyboardFocus means Exclusive is a real focus request: the
    // first map (while selecting) grants the keyboard, later ones just toggle it.

    // Mapped on the first region select, then never unmapped (see the header).
    property bool armed: false

    visible: root.armed
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-screenshot"
    WlrLayershell.keyboardFocus: root.selecting ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    mask: root.selecting ? null : emptyMask

    Region {
        id: emptyMask
        width: 0
        height: 0
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    property real startX: 0
    property real startY: 0
    property real curX: 0
    property real curY: 0
    property bool dragging: false

    readonly property real selX: Math.min(startX, curX)
    readonly property real selY: Math.min(startY, curY)
    readonly property real selW: Math.abs(curX - startX)
    readonly property real selH: Math.abs(curY - startY)

    function reset() {
        dragging = false;
        startX = startY = curX = curY = 0;
    }

    // Focus as soon as the overlay activates. Doing it synchronously happens
    // before the compositor has granted the keyboard focus, so defer.
    onSelectingChanged: {
        if (selecting) {
            armed = true;
            Qt.callLater(bg.forceActiveFocus);
        } else {
            reset();
        }
    }

    // Focus lands late: the compositor grants the layer keyboard focus a tick
    // after `selecting` flips, and Qt then re-parks activeFocusItem on the
    // contentItem. Retry until `bg` really has it (Esc also has the
    // focus-independent Shortcut below).
    Timer {
        interval: 40
        repeat: true
        running: root.selecting && !bg.activeFocus
        onTriggered: bg.forceActiveFocus()
    }

    // Belt: Esc must not depend on the focus item at all.
    Shortcut {
        sequence: "Escape"
        context: Qt.ApplicationShortcut
        enabled: root.selecting
        onActivated: Screenshot.cancelArea()
    }

    Item {
        id: bg
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: Screenshot.cancelArea()

        readonly property color dim: Qt.rgba(0, 0, 0, 0.4)

        // The frozen frame grabbed the instant area mode started. Displaying it
        // (rather than the live desktop) is what makes the screen look frozen.
        // Each monitor captures its OWN output (`grim -o NAME`), so this
        // overlay shows its own slice at native size — no offset, no global
        // mapping, no (0,0) normalization bug. Position/resolution/scale are
        // handled by the compositor placing each overlay on its own monitor.
        Image {
            anchors.fill: parent
            // Not even loaded while idle: the freeze is a full-output texture.
            source: root.selecting ? Screenshot.freezeUrlFor(Screenshot.monitorName(root.screen)) : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: Math.max(1, Math.round(width))
            sourceSize.height: Math.max(1, Math.round(height))
            cache: false
        }

        // Before a drag starts, cover the whole screen with one dim layer.
        // MUST stay gated on `selecting`: this surface is mapped for the shell's
        // whole life (crash mitigation), so an ungated layer dims the entire
        // desktop 40% black from boot.
        Rectangle {
            anchors.fill: parent
            color: bg.dim
            visible: root.selecting && !root.dragging
        }

        // Top strip
        Rectangle {
            visible: root.dragging
            color: bg.dim
            x: 0
            y: 0
            width: parent.width
            height: root.selY
        }
        // Bottom strip
        Rectangle {
            visible: root.dragging
            color: bg.dim
            x: 0
            y: root.selY + root.selH
            width: parent.width
            height: parent.height - (root.selY + root.selH)
        }
        // Left strip
        Rectangle {
            visible: root.dragging
            color: bg.dim
            x: 0
            y: root.selY
            width: root.selX
            height: root.selH
        }
        // Right strip
        Rectangle {
            visible: root.dragging
            color: bg.dim
            x: root.selX + root.selW
            y: root.selY
            width: parent.width - (root.selX + root.selW)
            height: root.selH
        }

        // Selection border
        Rectangle {
            visible: root.dragging
            x: root.selX
            y: root.selY
            width: root.selW
            height: root.selH
            color: "transparent"
            border.width: 2
            border.color: Colors.primary
        }

        // Live dimensions label, pinned to the top-left of the selection.
        Rectangle {
            visible: root.dragging && root.selW > 0 && root.selH > 0
            x: root.selX
            y: Math.max(0, root.selY - 26)
            width: label.implicitWidth + 16
            height: 22
            radius: Radii.pill(height)
            color: Settings.innerSurface(Colors.surface_container)
            opacity: 0.95

            Text {
                id: label
                anchors.centerIn: parent
                color: Colors.on_surface
                font.family: Fonts.fixed
                font.pixelSize: Math.round(13 * Settings.fontScale)
                text: Math.round(root.selW) + " x " + Math.round(root.selH)
            }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.CrossCursor

            onPressed: (mouse) => {
                if (mouse.button === Qt.RightButton) {
                    Screenshot.cancelArea();
                    return;
                }
                root.startX = mouse.x;
                root.startY = mouse.y;
                root.curX = mouse.x;
                root.curY = mouse.y;
                root.dragging = true;
            }
            onPositionChanged: (mouse) => {
                if (!root.dragging)
                    return;
                root.curX = mouse.x;
                root.curY = mouse.y;
            }
            onReleased: (mouse) => {
                if (mouse.button !== Qt.LeftButton || !root.dragging)
                    return;
                root.curX = mouse.x;
                root.curY = mouse.y;
                const w = Math.round(root.selW);
                const h = Math.round(root.selH);
                if (w <= 0 || h <= 0) {
                    Screenshot.cancelArea();
                    return;
                }
                // Local to THIS monitor's overlay; the crop comes from this
                // monitor's own `grim -o` freeze, so no translation needed.
                Screenshot.confirmArea(
                    Screenshot.monitorName(root.screen),
                    Math.round(root.selX),
                    Math.round(root.selY),
                    w, h);
            }
        }
    }
}
