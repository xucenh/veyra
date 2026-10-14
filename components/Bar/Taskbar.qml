import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets
import qs.services

// Taskbar: one icon button per window on this bar's active workspace,
// ordered left-to-right exactly like the Hyprland layout orders them.
//
// Ordering is a single rule for every layout (scrolling, dwindle, monocle):
// sort by the window's layout position (at.x, then at.y), so the most
// left-top window is leftmost and the most bottom-right is rightmost. Two
// windows stacked in one scrolling column share x, so the top one (smaller
// y) lands left of the bottom one. Monocle stacks every window at the same
// position, so the sort falls through to focusHistoryID (oldest left).
//
// Data comes from the Hyprland module Quickshell already owns (one IPC
// socket, zero new processes): membership/filtering from live `toplevel`
// props, positions from `lastIpcObject.at` after `refreshToplevels()`.
// A Rust helper would open a SECOND Hyprland socket plus fork hyprctl plus
// `qs ipc` per change — strictly more CPU/RAM for the same bytes, so there
// is deliberately no qsnative involvement.
//
// Geometry: every slot lives in `slots`, a zero-width item anchored to the
// taskbar's horizontal centre. Its origin never moves, so when the window
// count changes (and the taskbar's width/position re-centres in the bar) the
// slot frame stays put and the focus circle animates from where it really
// was. Slot i centre = (i - (count-1)/2) * step, so x=0 is the taskbar
// centre: between two icons for count 2, the middle icon centred for count 3.
//
// Signal-driven only: every refresh is answered from a signal handler.
// Same-workspace swaps (SUPER+SHIFT+H/L/K/J, brackets) emit zero Hyprland
// IPC events, so the move keybinds in hyprland.lua call
// `qs ipc call taskbar layoutsync` right after the dispatch — that IPC
// arrival IS the event, no timer or poll anywhere.
Item {
    id: root

    required property int barHeight
    property var monitor: null

    readonly property real btnSize: Math.round(barHeight * 0.72)
    readonly property int gap: 4
    readonly property real step: btnSize + gap

    implicitWidth: contentWidth
    implicitHeight: barHeight
    width: contentWidth

    property int stateRevision: 0

    readonly property var activeWs: monitor ? monitor.activeWorkspace : Hyprland.focusedWorkspace

    function addrOf(tl): string {
        let a = String(tl.address || "");
        if (a !== "" && !a.startsWith("0x"))
            a = "0x" + a;
        return a;
    }

    function entryOf(tl): var {
        const o = tl.lastIpcObject || {};
        for (const key of [o.initialClass, o.class]) {
            const name = String(key || "");
            if (name === "")
                continue;
            const entry = DesktopEntries.heuristicLookup(name);
            if (entry)
                return entry;
        }
        return null;
    }

    function iconOf(tl): string {
        const entry = entryOf(tl);
        return (entry && entry.icon) ? Quickshell.iconPath(entry.icon, true) : "";
    }

    // Plain-data snapshot, sorted like the layout. Only scalars are stored
    // (addr/geometry/state/title/icon/actions) — NEVER the live `tl` or
    // `DesktopEntry` QObjects. Those are destroyed on the C++ side while our
    // bindings/delegates still evaluate (window close, workspace switch,
    // DesktopEntries rescan), and dereferencing the stale wrapper segfaults
    // the shell in Qt::endPropertyUpdateGroup via the socket notifier.
    // Freshness comes from `stateRevision`: focus changes emit Hyprland
    // activewindow/workspace events, titles emit windowtitle events, and the
    // per-toplevel listeners below bump on every IPC/workspace change.
    // Pinned windows show on every workspace of their own monitor.
    readonly property var windows: {
        stateRevision;
        const aw = root.activeWs;
        if (!aw)
            return [];
        const out = [];
        for (const tl of Hyprland.toplevels.values) {
            const o = tl.lastIpcObject || {};
            const tw = tl.workspace;
            const wsMatch = tw && tw.id === aw.id;
            const pinMatch = o.pinned && tl.monitor && root.monitor
                && tl.monitor.name === root.monitor.name;
            if (!wsMatch && !pinMatch)
                continue;
            const at = o.at || [0, 0];
            const entry = entryOf(tl);
            const acts = entry && entry.actions ? entry.actions : [];
            const plainActs = [];
            for (let i = 0; i < acts.length; i++)
                plainActs.push({
                    name: acts[i].name || "",
                    execString: acts[i].execString || "",
                    icon: acts[i].icon || ""
                });
            const title = String(tl.title || "");
            out.push({
                addr: addrOf(tl),
                x: +at[0] || 0,
                y: +at[1] || 0,
                f: +(o.focusHistoryID ?? o.focusHistoryId ?? 0) || 0,
                icon: iconOf(tl),
                active: !!tl.activated,
                urgent: !!tl.urgent,
                title: title,
                initial: (title !== "" ? title : "?").charAt(0).toUpperCase(),
                winClass: String(o.class || o.initialClass || ""),
                floating: o.floating === true,
                pinned: o.pinned === true,
                actions: plainActs,
                runInTerminal: entry ? !!entry.runInTerminal : false,
                workingDirectory: entry ? String(entry.workingDirectory || "") : ""
            });
        }
        out.sort((a, b) => a.x - b.x || a.y - b.y || a.f - b.f
            || (a.addr < b.addr ? -1 : a.addr > b.addr ? 1 : 0));
        return out;
    }

    // Address of the window whose right-click menu is open ("" = none).
    // Matched by address, not index: the sorted list re-sorts under an open
    // menu, and a closed window simply matches nothing, keeping the menu shut.
    // Bar.qml syncs the shared TaskbarTip (tooltip + menu morph) off
    // menuAddr/hoverAddr.
    // Hovered address whose tooltip delay already elapsed ("" = none).
    // Bar seats the shared TaskbarTip off menuWin/hoverWin (menu wins).
    property string hoverAddr: ""

    readonly property var hoverWin: addrWin(hoverAddr)

    property string menuAddr: ""

    function addrWin(addr): var {
        if (addr === "")
            return null;
        for (const w of root.windows)
            if (w.addr === addr)
                return w;
        return null;
    }

    function buttonFor(addr): var {
        if (addr === "")
            return null;
        for (let i = 0; i < winRepeater.count; i++) {
            const it = winRepeater.itemAt(i);
            if (it && it.win && it.win.addr === addr)
                return it;
        }
        return null;
    }

    readonly property var menuWin: addrWin(menuAddr)

    readonly property int count: windows.length

    readonly property real contentWidth: count > 0 ? count * btnSize + (count - 1) * gap : 0

    // Left edge of slot `i` in the `slots` frame (centre-origin). Used by the
    // icons AND the focus circle, so both always agree on where a slot is.
    function slotX(i: int): real {
        return (i - (count - 1) / 2) * step - btnSize / 2;
    }

    // Index of the focused window in the sorted list, -1 when none is on this bar.
    // Reads the cached `active` snapshot (never the live `tl`): focus changes
    // arrive as Hyprland activewindow/workspace events, which bump
    // `stateRevision` and rebuild `windows` on the same tick.
    readonly property int activeIndex: {
        const list = root.windows;
        for (let i = 0; i < list.length; i++)
            if (list[i].active)
                return i;
        return -1;
    }

    function focusAddr(addr) {
        if (addr)
            Hyprland.dispatch('hl.dsp.focus({ window = "address:' + addr + '" })');
    }

    function closeAddr(addr) {
        if (addr)
            Hyprland.dispatch("hl.dsp.window.close({ window = 'address:" + addr + "' })");
    }

    function floatAddr(addr) {
        if (addr)
            Hyprland.dispatch("hl.dsp.window.float({ action = 'toggle', window = 'address:" + addr + "' })");
    }

    function pinAddr(addr) {
        if (addr)
            Hyprland.dispatch("hl.dsp.window.pin({ window = 'address:" + addr + "' })");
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
        focusAddr(root.windows[i].addr);
    }

    // One socket roundtrip per layout-affecting Hyprland event. Title changes
    // carry no geometry, so they only bump the revision. Intra-workspace swaps
    // emit no Hyprland event, so hyprland.lua sends `qs ipc call taskbar
    // layoutsync` (handler in shell.qml) after each swap. `refreshToplevels()`
    // answers async: fresh `at` lands through `onLastIpcObjectChanged` below.

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            root.stateRevision++;
            if (event.name !== "windowtitle" && event.name !== "windowtitlev2")
                Hyprland.refreshToplevels();
        }
    }

    Connections {
        target: Hyprland.toplevels
        function onValuesChanged() {
            root.stateRevision++;
        }
    }

    // `windows` reads `tl.lastIpcObject` through a JS loop var, which QML
    // does not track as a binding dependency — so the `refreshToplevels()`
    // roundtrip landed silently and the sort stayed stale until the next
    // focus change bumped `stateRevision`. One listener per toplevel
    // re-bumps explicitly when fresh positions arrive.
    Instantiator {
        model: Hyprland.toplevels
        delegate: Connections {
            required property var modelData
            target: modelData
            function onLastIpcObjectChanged() {
                root.stateRevision++;
            }
            function onWorkspaceChanged() {
                root.stateRevision++;
            }
        }
    }

    Connections {
        target: Hyprland.workspaces
        function onValuesChanged() {
            root.stateRevision++;
        }
    }

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            root.stateRevision++;
        }
    }

    Component.onCompleted: Hyprland.refreshToplevels()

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
                readonly property string winAddr: hasWin ? (win.addr || "") : ""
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
                        const addr = btn.winAddr;
                        if (mouse.button === Qt.MiddleButton) {
                            root.closeAddr(addr);
                        } else if (mouse.button === Qt.RightButton) {
                            if (root.menuAddr === addr)
                                root.menuAddr = "";
                            else
                                root.menuAddr = addr;
                        } else {
                            if (root.menuAddr === addr)
                                root.menuAddr = "";
                            root.focusAddr(addr);
                        }
                    }
                    onContainsMouseChanged: {
                        if (hover.containsMouse)
                            tipDelay.restart();
                        else {
                            tipDelay.stop();
                            if (root.hoverAddr === btn.winAddr)
                                root.hoverAddr = "";
                        }
                    }
                }

                // Tooltip delay: the shared TaskbarTip (PopupBase) opens off
                // hoverAddr, so hovering only arms the address here. Reads the
                // cached plain addr (never a live toplevel): the delegate can
                // outlive a model rebuild by one frame.
                Timer {
                    id: tipDelay
                    interval: 800
                    onTriggered: {
                        if (hover.containsMouse && btn.winAddr !== "")
                            root.hoverAddr = btn.winAddr;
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
