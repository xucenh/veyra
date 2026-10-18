import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs.services

// Taskbar visuals + interaction, compositor-agnostic: one icon button per
// window on this bar's active workspace, a sliding focus circle, wheel
// cycling, hover/menu key state. The backend (TaskbarHyprland /
// TaskbarNiri) supplies PLAIN DATA and answers the action signals — this
// file must never import Quickshell.Hyprland or Niri, so exactly one
// compositor module is loaded per session.
//
// `windows`: array of plain objects, already filtered (only this bar's
// active workspace) and sorted (layout order) by the backend:
//   key              opaque window identity (Hyprland address / niri id),
//                    passed back through the focus/close/float/pin signals
//   icon             resolved icon path ("" → initial letter)
//   initial          fallback letter
//   active           is the compositor's focused window
//   urgent           urgency hint
//   title, winClass  for the shared tooltip/menu snapshot
//   floating, pinned state shown in the menu
//   actions          plain [{name,execString,icon}] from the app's .desktop
//   runInTerminal, workingDirectory  for action launches
//
// Geometry: every slot lives in `slots`, a zero-width item anchored to the
// taskbar's horizontal centre. Its origin never moves, so when the window
// count changes (and the taskbar's width/position re-centres in the bar) the
// slot frame stays put and the focus circle animates from where it really
// was. Slot i centre = (i - (count-1)/2) * step, so x=0 is the taskbar
// centre: between two icons for count 2, the middle icon centred for count 3.
Item {
    id: root

    required property int barHeight

    property var windows: []
    // Menu capabilities of the current backend (niri cannot pin).
    property bool canFloat: false
    property bool canPin: false

    signal focusRequested(key: string)
    signal closeRequested(key: string)
    signal floatRequested(key: string)
    signal pinRequested(key: string)

    readonly property real btnSize: Math.round(barHeight * 0.72)
    readonly property int gap: 4
    readonly property real step: btnSize + gap

    implicitWidth: contentWidth
    implicitHeight: barHeight
    width: contentWidth

    // Key of the window whose right-click menu is open ("" = none), and of
    // the hovered window whose tooltip delay already elapsed. Matched by key,
    // not index: the sorted list re-sorts under an open menu, and a closed
    // window simply matches nothing, keeping the menu shut. Bar.qml syncs the
    // shared TaskbarTip (tooltip + menu morph) off menuKey/hoverKey, and the
    // tip resolves its row with `winForKey()` AT SYNC TIME. It must never read
    // a derived `hoverWin`/`menuWin` property: those bindings are still dirty
    // while the change handler runs, so sync saw the PREVIOUS window (or null)
    // — the tip opened only AFTER the pointer left and then never closed.
    property string hoverKey: ""
    property string menuKey: ""

    // TEMP DIAG
    // TEMP DIAG
    onHoverKeyChanged: console.log("TEMP strip " + (root.screen ? root.screen.name : "?") + " hoverKey=" + root.hoverKey)
    onMenuKeyChanged: console.log("TEMP strip " + (root.screen ? root.screen.name : "?") + " menuKey=" + root.menuKey)

    IpcHandler {
        target: "taskbardbg"

        function dump(): void {
            const o = root.mapToItem(null, 0, 0);
            console.log("TEMP strip screen=" + (root.screen ? root.screen.name : "?") + " geo x=" + Math.round(o.x) + " y=" + Math.round(o.y) + " w=" + Math.round(root.width) + " h=" + Math.round(root.height) + " count=" + root.count + " hover=" + root.hoverKey + " menu=" + root.menuKey);
            for (let i = 0; i < winRepeater.count; i++) {
                const it = winRepeater.itemAt(i);
                if (!it)
                    continue;
                const p = it.mapToItem(null, 0, 0);
                console.log("TEMP btn " + i + " key=" + it.winKey + " sx=" + Math.round(p.x) + " sy=" + Math.round(p.y) + " w=" + Math.round(it.width) + " h=" + Math.round(it.height) + " hovered=" + it.hover.containsMouse);
            }
        }

        function setHover(k: string): void {
            root.hoverKey = k;
        }

        function setMenu(k: string): void {
            root.menuKey = k;
        }
    }

    function winForKey(key): var {
        if (key === "")
            return null;
        for (const w of root.windows)
            if (w.key === key)
                return w;
        return null;
    }

    function buttonFor(key): var {
        if (key === "")
            return null;
        for (let i = 0; i < winRepeater.count; i++) {
            const it = winRepeater.itemAt(i);
            if (it && it.win && it.win.key === key)
                return it;
        }
        return null;
    }

    readonly property int count: windows.length

    readonly property real contentWidth: count > 0 ? count * btnSize + (count - 1) * gap : 0

    // Left edge of slot `i` in the `slots` frame (centre-origin). Used by the
    // icons AND the focus circle, so both always agree on where a slot is.
    function slotX(i: int): real {
        return (i - (count - 1) / 2) * step - btnSize / 2;
    }

    // Index of the focused window in the sorted list, -1 when none is on this
    // bar. Reads the snapshot's `active` flag (never a live compositor
    // object): the backend rebuilds `windows` on the same tick as a focus
    // change.
    readonly property int activeIndex: {
        const list = root.windows;
        for (let i = 0; i < list.length; i++)
            if (list[i].active)
                return i;
        return -1;
    }

    function cycle(backward: bool) {
        const n = root.windows.length;
        if (n < 2)
            return;
        let i = root.windows.findIndex(w => w.active);
        if (i === -1)
            i = backward ? n - 1 : 0;
        else
            i = (i + (backward ? -1 : 1) + n) % n;
        root.focusRequested(root.windows[i].key);
    }

    // Fixed-origin frame: zero width, centred on the taskbar. Never moves
    // when the count changes, so every x animation starts from the true
    // on-screen position.
    Item {
        id: slots

        anchors.horizontalCenter: parent.horizontalCenter
        width: 0
        height: root.height

        // Sliding circle behind the focused button, same motion as the Workspaces
        // pill. Declared before the icons so they paint above it.
        Rectangle {
            id: indicator

            visible: root.activeIndex >= 0
            width: root.btnSize
            height: root.btnSize
            radius: height / 2
            color: Colors.primary
            y: (slots.height - height) / 2
            x: root.activeIndex >= 0 ? root.slotX(root.activeIndex) : 0

            Behavior on x {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }
        }

        Repeater {
            id: winRepeater
            model: root.count

            Rectangle {
                id: btn

                required property int index

                // Plain snapshot for this slot. `windows` is rebuilt on every
                // state change, so during the rebuild this index can briefly
                // outlive the array — guard everything and render empty.
                readonly property var win: root.windows[index]
                readonly property bool hasWin: !!win
                readonly property bool isActive: hasWin && !!win.active
                readonly property string winKey: hasWin ? (win.key || "") : ""
                readonly property string winIcon: hasWin ? (win.icon || "") : ""
                readonly property string winInitial: hasWin ? (win.initial || "?") : "?"
                readonly property bool winUrgent: hasWin ? !!win.urgent : false

                width: root.btnSize
                height: root.btnSize
                x: root.slotX(index)
                y: (slots.height - height) / 2
                radius: height / 2
                color: !isActive && hover.containsMouse ? Colors.surface_container_high : "transparent"

                Behavior on x {
                    enabled: Settings.animationsEnabled
                    NumberAnimation {
                        duration: 240
                        easing.type: Easing.OutCubic
                    }
                }

                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation {
                        duration: 150
                    }
                }

                IconImage {
                    anchors.centerIn: parent
                    implicitSize: Math.round(root.btnSize * 0.62)
                    source: btn.winIcon
                    smooth: true
                    visible: btn.winIcon !== ""
                }

                Text {
                    anchors.centerIn: parent
                    visible: btn.winIcon === ""
                    text: btn.winInitial
                    color: btn.isActive ? Colors.on_primary : Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.btnSize * 0.42 * Settings.fontScale)
                    font.bold: true
                }

                Rectangle {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: 2
                    width: 8
                    height: 8
                    radius: 4
                    color: Colors.error
                    visible: btn.winUrgent && !btn.isActive
                }

                MouseArea {
                    id: hover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                    onClicked: mouse => {
                        const key = btn.winKey;
                        if (mouse.button === Qt.MiddleButton) {
                            root.closeRequested(key);
                        } else if (mouse.button === Qt.RightButton) {
                            if (root.menuKey === key)
                                root.menuKey = "";
                            else
                                root.menuKey = key;
                        } else {
                            if (root.menuKey === key)
                                root.menuKey = "";
                            root.focusRequested(key);
                        }
                    }
                    onContainsMouseChanged: {
                        if (hover.containsMouse) {
                            // Came back before the grace period ran out: cancel
                            // the pending hide and (re-)arm the show timer.
                            hideDelay.stop();
                            tipDelay.restart();
                        } else {
                            // Hover lost: do NOT hide instantly — the pointer
                            // is usually still travelling (toward the tooltip's
                            // own row, or off along the bar). 0.5s grace, then
                            // clear the key, and only if this button still owns
                            // it.
                            tipDelay.stop();
                            hideDelay.restart();
                        }
                    }
                }

                // Tooltip delay: 1s of continuous hover before the shared
                // TaskbarTip (PopupBase) opens off hoverKey, so hovering here
                // only arms the key. Reads the cached plain key (never a live
                // window): the delegate can outlive a model rebuild by one
                // frame.
                Timer {
                    id: tipDelay
                    interval: 1000
                    onTriggered: {
                        if (hover.containsMouse && btn.winKey !== "")
                            root.hoverKey = btn.winKey;
                    }
                }

                // Hover-lost grace period (see onContainsMouseChanged above).
                // Not an animation, so it is deliberately NOT gated on
                // Settings.animationsEnabled: it is how the tip stays
                // reachable while the pointer is in transit.
                Timer {
                    id: hideDelay
                    interval: 500
                    onTriggered: {
                        if (root.hoverKey === btn.winKey)
                            root.hoverKey = "";
                    }
                }
            }
        }
    }

    // Wheel cycles focus through the sorted windows. Right-click opens the
    // window menu (accepted above, so it never reaches the bar's
    // controlcenter opener); empty bar space still does.
    WheelHandler {
        onWheel: event => root.cycle(event.angleDelta.y > 0)
    }
}
