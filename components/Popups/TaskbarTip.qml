import QtQuick
import Quickshell
import qs.services

// Taskbar tooltip + menu on ONE PopupBase surface. Hover shows the tooltip
// pill; left/right-click "expands" it into the menu in place: the surface
// stays mapped, the shell width/height ease to the new size (PopupBase
// Behaviors), old content fades out, new content fades in, bg color and
// corner radius cross-fade — the PopupHost panel-swap pattern, miniaturized.
// Closing the menu while still hovering morphs back into the tooltip.
//
// Driven by Bar.qml off Taskbar.menuKey/hoverKey (menu wins): sync() snapshots
// PLAIN data (key/title/class/state/actions) into the props below and opens,
// or closes when both keys are empty. The row itself is fetched with
// `taskbar.winForKey(key)` inside sync() — NEVER through a bound
// `menuWin`/`hoverWin` property, whose JS binding is still dirty when the
// key-change handler runs (that ordering bug opened the tip only after the
// pointer left, and then never closed it).
// Content and sizes bind ONLY to the snapshot —
// never to a live toplevel or DesktopEntry: those QObjects are destroyed on
// the C++ side while the fade still evaluates (close, workspace switch,
// DesktopEntries rescan), and touching the stale wrapper segfaults the shell.
// Clearing an address mid-fade would also collapse the rows before it ends.
//
// Gap is tighter than every other popup (barGap 2, the one sanctioned
// exception to the shared-gap rule): tip and menu must read attached to the
// button, not floating like a panel.
PopupBase {
    id: root

    property var taskbar: null

    // Plain snapshot of the shown window. Copied in sync(), read by every
    // binding below. Never holds a live window/DesktopEntry (see above). The
    // key is opaque and goes back out through the taskbar's verbs, which are
    // the session's own (Hyprland dispatch / niri action).
    property string shownKey: ""
    property string shownTitle: ""
    property string shownClass: ""
    // Owning process of the shown window (0 = backend cannot tell).
    property int shownPid: 0
    property bool shownFloating: false
    property bool shownPinned: false
    property var shownActions: []
    property bool shownRunInTerminal: false
    property string shownWorkDir: ""
    property string shownMode: ""

    barGap: 2
    radius: shownMode === "menu" ? Radii.fixed(20) : Radii.pill(settledHeight)
    contentColor: shownMode === "menu" ? Colors.surface : Colors.surface_container_highest
    // The attached tooltip pill never draws a hairline (a seam against the bar);
    // expanding into the MENU gives it a real panel border, like any other panel.
    contentBorderWidth: shownMode === "menu" ? Settings.border : 0
    // No focus theft for a hover tooltip; the menu grabs (outside-click/Esc).
    focusGrab: shownMode === "menu"

    contentWidth: shownMode === "menu" ? 232 : tipBox.implicitWidth
    contentHeight: shownMode === "menu" ? menuCol.implicitHeight + 16 : tipBox.implicitHeight

    property real tipOpacity: shownMode === "tip" ? 1 : 0
    property real menuOpacity: shownMode === "menu" ? 1 : 0

    Behavior on radius {
        enabled: root.isOpen && Settings.animationsEnabled
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }
    // Hairline fades in with the menu morph instead of popping at the switch.
    Behavior on contentBorderWidth {
        enabled: root.isOpen && Settings.animationsEnabled
        NumberAnimation {
            duration: 200
        }
    }
    Behavior on contentColor {
        enabled: root.isOpen && Settings.animationsEnabled
        ColorAnimation {
            duration: 200
        }
    }
    Behavior on tipOpacity {
        enabled: root.isOpen && Settings.animationsEnabled
        NumberAnimation {
            duration: 180
        }
    }
    Behavior on menuOpacity {
        enabled: root.isOpen && Settings.animationsEnabled
        NumberAnimation {
            duration: 180
        }
    }

    // Full reset once the close finished (the surface stays mapped, so the
    // hook is `closeSettled`, not `visibleChanged`): the next sync snapshots
    // fresh before opening, so a reopened tip can never flash the previous menu
    // rows mid-fade. Also drops the anchor item: its button delegate dies with
    // the model rebuild (workspace switch), and seating off a destroyed item
    // crashes.
    onCloseSettled: {
        root.anchorItem = null;
        root.shownKey = "";
        root.shownTitle = "";
        root.shownClass = "";
        root.shownPid = 0;
        root.shownFloating = false;
        root.shownPinned = false;
        root.shownActions = [];
        root.shownRunInTerminal = false;
        root.shownWorkDir = "";
        root.shownMode = "";
    }

    // Live split-tunnel membership of the shown window. `Mullvad.excluded` is
    // read here so the menu row flips as soon as the daemon's list changes.
    readonly property bool bypassed: root.shownPid > 0 && Mullvad.isExcluded(root.shownPid)

    readonly property var menuRows: {
        const acts = root.shownActions || [];
        const rows = [];
        for (let i = 0; i < acts.length; i++)
            rows.push({
                kind: "action",
                label: acts[i].name,
                state: "",
                index: i,
                danger: false
            });
        if (acts.length > 0)
            rows.push({
                kind: "sep"
            });
        // Capability-gated: niri has no pinning and no per-window float, so
        // the rows simply do not exist there.
        if (root.capFloat)
            rows.push({
                kind: "float",
                label: "Floating",
                state: root.shownFloating ? "on" : "off",
                danger: false
            });
        if (root.capPin)
            rows.push({
                kind: "pin",
                label: "Pin",
                state: root.shownPinned ? "on" : "off",
                danger: false
            });
        // Split tunneling for a RUNNING window: `mullvad split-tunnel add <pid>`
        // takes the window's own pid (niri's window model and Hyprland's raw
        // client JSON both carry it; pid 0 = unknown, and then the row simply
        // does not exist). Only while the tunnel is up.
        // `Mullvad.excluded` is referenced here on purpose: the row is a
        // TOGGLE, so its label has to flip the moment the list changes.
        if (Mullvad.available && Mullvad.connected && root.shownPid > 0)
            rows.push({
                kind: "bypass",
                // Already bypassed -> the row turns into its undo.
                label: root.bypassed ? "stop bypassing vpn" : "bypass vpn",
                state: root.bypassed ? "on" : "off",
                danger: false
            });
        rows.push({
            kind: "close",
            label: "Close",
            state: "",
            danger: true
        });
        return rows;
    }

    function sync() {
        // Resolve the keys ONCE, live: the keys are the taskbar's state of
        // record, the row behind them is plain data (TaskbarStrip.windows).
        const tb = root.taskbar;
        const menuKey = tb ? String(tb.menuKey || "") : "";
        const hoverKey = tb ? String(tb.hoverKey || "") : "";
        const key = menuKey !== "" ? menuKey : hoverKey;
        // Row lookup by key at sync time — a function call on plain data, so it
        // can never read a stale bound property (see the note about
        // menuWin/hoverWin at the top of this file). `menuKey` wins, but a
        // menu row that no longer exists (window closed) yields null and the
        // tip shuts instead of ghosting.
        const w = key !== "" && tb && tb.winForKey ? tb.winForKey(key) : null;
        const m = w ? (menuKey !== "" ? "menu" : "tip") : "";
        if (m === "") {
            root.anchorItem = null;
            root.close();
            return;
        }
        // Snapshot scalars NOW: `w` is a plain row today, but even so never
        // keep the reference — the next model rebuild replaces the object.
        root.shownKey = w.key || "";
        root.shownTitle = w.title || "";
        root.shownClass = w.winClass || "";
        root.shownPid = +w.pid || 0;
        root.shownFloating = !!w.floating;
        root.shownPinned = !!w.pinned;
        root.shownActions = w.actions || [];
        root.shownRunInTerminal = !!w.runInTerminal;
        root.shownWorkDir = w.workingDirectory || "";
        if (root.taskbar)
            root.anchorItem = root.taskbar.buttonFor(root.shownKey);
        root.shownMode = m;
        root.updateSeat();
        root.open();
        // One status read per right-click: the bypass row must never act on a
        // stale `connected`, and nothing polls while no surface is open.
        if (m === "menu") {
            Mullvad.refresh();
            // The bypass row toggles, so the pid list must be current before the
            // label is decided (one small fork, only while the daemon answers).
            if (Mullvad.available && Mullvad.daemonUp)
                Mullvad.refreshExcluded();
        }
    }

    // Split tunneling for an already running window: the pid is the window's
    // own, so the exclusion is exact (an app id is NOT a process name).
    function bypassWin() {
        Mullvad.togglePid(root.shownPid);
    }

    // Session verbs live on the taskbar (TaskbarHyprland / TaskbarNiri);
    // this file stays compositor-agnostic. `capFloat`/`capPin` mirror the
    // backend's capabilities so a row can never call a verb it does not have.
    readonly property bool capFloat: !!root.taskbar && root.taskbar.canFloat
    readonly property bool capPin: !!root.taskbar && root.taskbar.canPin

    function floatWin() {
        if (root.capFloat && root.shownKey !== "")
            root.taskbar.floatKey(root.shownKey);
    }

    function pinWin() {
        if (root.capPin && root.shownKey !== "")
            root.taskbar.pinKey(root.shownKey);
    }

    function closeWin() {
        if (root.shownKey !== "")
            root.taskbar.closeKey(root.shownKey);
    }

    // Run one .desktop Action. Quickshell exposes the action's Exec string
    // but no execute() for it, so expand field codes here: %i/%c have local
    // answers, %f/%F/%u/%U/%k need a file/URL/desktop-path context a menu
    // click cannot provide and are dropped, %% is a literal %. Terminal
    // wrap mirrors Launcher.spawn (DesktopEntry.execute ignores
    // runInTerminal, and so must we). Plain-data only: the caller passes the
    // snapshotted action + terminal flags, never a live DesktopEntry.
    function runAction(action, runInTerminal: bool, workDir: string) {
        if (!action)
            return;
        const raw = String(action.execString || "");
        const toks = [];
        let cur = "", quoted = false;
        for (let i = 0; i < raw.length; i++) {
            const c = raw[i];
            if (c === '"')
                quoted = !quoted;
            else if (c === " " && !quoted) {
                if (cur !== "") {
                    toks.push(cur);
                    cur = "";
                }
            } else
                cur += c;
        }
        if (cur !== "")
            toks.push(cur);
        const argv = [];
        for (const t of toks) {
            if (t === "%i") {
                const ic = String(action.icon || "");
                if (ic !== "")
                    argv.push("--icon", ic);
            } else if (t === "%c") {
                argv.push(String(action.name || ""));
            } else if (t === "%%") {
                argv.push("%");
            } else if (t.startsWith("%")) {
                continue;
            } else {
                argv.push(t);
            }
        }
        if (argv.length === 0)
            return;
        const term = (Launcher.terminal || "") !== "" ? Launcher.terminal : "xterm";
        if (runInTerminal)
            Quickshell.execDetached({
                command: [term, "-e"].concat(argv),
                workingDirectory: workDir
            });
        else
            Quickshell.execDetached({
                command: argv,
                workingDirectory: workDir
            });
    }

    function activateRow(kind: string, index: int) {
        if (kind === "float")
            root.floatWin();
        else if (kind === "pin")
            root.pinWin();
        else if (kind === "bypass")
            root.bypassWin();
        else if (kind === "close")
            root.closeWin();
        else if (kind === "action" && index >= 0 && index < root.shownActions.length)
            root.runAction(root.shownActions[index], root.shownRunInTerminal, root.shownWorkDir);
        if (root.taskbar)
            root.taskbar.menuKey = "";
    }

    // Tooltip pill. Fills the shell (shell is exactly this size in tip mode)
    // so the morph only ever resizes the shell, never this.
    Item {
        id: tipBox
        anchors.fill: parent
        opacity: root.tipOpacity
        visible: opacity > 0

        implicitWidth: Math.min(tipText.implicitWidth + 20, 280)
        implicitHeight: tipText.implicitHeight + 12

        Text {
            id: tipText
            anchors.centerIn: parent
            width: parent.width - 20
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            maximumLineCount: 1
            text: root.shownTitle !== "" ? root.shownTitle : root.shownClass
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(12 * Settings.fontScale)
        }
    }

    Column {
        id: menuCol
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: 8
        spacing: 2
        opacity: root.menuOpacity
        visible: opacity > 0

        Text {
            width: parent.width - 16
            x: 8
            text: root.shownClass
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(13 * Settings.fontScale)
            font.bold: true
            elide: Text.ElideRight
            maximumLineCount: 1
        }

        Text {
            width: parent.width - 16
            x: 8
            visible: text !== ""
            text: root.shownTitle
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(11 * Settings.fontScale)
            elide: Text.ElideRight
            maximumLineCount: 1
        }

        Repeater {
            model: root.menuRows

            Loader {
                required property var modelData
                width: menuCol.width
                sourceComponent: modelData.kind === "sep" ? sepComp : rowComp
                property var row: modelData

                Component {
                    id: sepComp

                    Rectangle {
                        width: menuCol.width - 24
                        x: 12
                        height: 1
                        color: Settings.innerSurface(Colors.surface_container_high)
                    }
                }

                Component {
                    id: rowComp

                    Rectangle {
                        width: menuCol.width
                        height: 34
                        radius: Radii.pill(height)
                        color: rowHover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent"

                        Behavior on color {
                            enabled: Settings.animationsEnabled
                            ColorAnimation {
                                duration: 150
                            }
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: row.label
                            color: row.danger === true ? Colors.error : Colors.on_surface
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(13 * Settings.fontScale)
                        }

                        Text {
                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            visible: row.state !== ""
                            text: row.state
                            color: Colors.on_surface_variant
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(12 * Settings.fontScale)
                        }

                        MouseArea {
                            id: rowHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.activateRow(row.kind, row.index || 0)
                        }
                    }
                }
            }
        }
    }
}
