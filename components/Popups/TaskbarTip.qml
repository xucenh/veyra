import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services

// Taskbar tooltip + menu on ONE PopupBase surface. Hover shows the tooltip
// pill; left/right-click "expands" it into the menu in place: the surface
// stays mapped, the shell width/height ease to the new size (PopupBase
// Behaviors), old content fades out, new content fades in, bg color and
// corner radius cross-fade — the PopupHost panel-swap pattern, miniaturized.
// Closing the menu while still hovering morphs back into the tooltip.
//
// Driven by Bar.qml off Taskbar.menuWin/hoverWin (menu wins): sync() snapshots
// PLAIN data (addr/title/class/state/actions) into the props below and opens,
// or closes when both are null. Content and sizes bind ONLY to the snapshot —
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
    property var menuWin: null
    property var hoverWin: null

    // Plain snapshot of the shown window. Copied in sync(), read by every
    // binding below. Never holds the live toplevel/DesktopEntry (see above).
    property string shownAddr: ""
    property string shownTitle: ""
    property string shownClass: ""
    property bool shownFloating: false
    property bool shownPinned: false
    property var shownActions: []
    property bool shownRunInTerminal: false
    property string shownWorkDir: ""
    property string shownMode: ""

    barGap: 2
    radius: shownMode === "menu" ? 20 : Math.max(1, settledHeight / 2)
    contentColor: shownMode === "menu" ? Colors.surface : Colors.surface_container_highest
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

    // Full reset once hidden: the next sync snapshots fresh before opening,
    // so a reopened tip can never flash the previous menu rows mid-fade.
    // Also drops the anchor item: its button delegate dies with the model
    // rebuild (workspace switch), and seating off a destroyed item crashes.
    onVisibleChanged: {
        if (!visible) {
            root.anchorItem = null;
            root.shownAddr = "";
            root.shownTitle = "";
            root.shownClass = "";
            root.shownFloating = false;
            root.shownPinned = false;
            root.shownActions = [];
            root.shownRunInTerminal = false;
            root.shownWorkDir = "";
            root.shownMode = "";
        }
    }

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
        rows.push({
            kind: "float",
            label: "Floating",
            state: root.shownFloating ? "on" : "off",
            danger: false
        });
        rows.push({
            kind: "pin",
            label: "Pin",
            state: root.shownPinned ? "on" : "off",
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
        const m = root.menuWin ? "menu" : (root.hoverWin ? "tip" : "");
        if (m === "") {
            root.anchorItem = null;
            root.close();
            return;
        }
        const w = root.menuWin || root.hoverWin;
        // Snapshot scalars NOW: `w` is a plain row today, but even so never
        // keep the reference — the next model rebuild replaces the object.
        root.shownAddr = w.addr || "";
        root.shownTitle = w.title || "";
        root.shownClass = w.winClass || "";
        root.shownFloating = !!w.floating;
        root.shownPinned = !!w.pinned;
        root.shownActions = w.actions || [];
        root.shownRunInTerminal = !!w.runInTerminal;
        root.shownWorkDir = w.workingDirectory || "";
        if (root.taskbar)
            root.anchorItem = root.taskbar.buttonFor(root.shownAddr);
        root.shownMode = m;
        root.updateSeat();
        root.open();
    }

    function floatWin() {
        if (root.shownAddr !== "")
            Hyprland.dispatch("hl.dsp.window.float({ action = 'toggle', window = 'address:" + root.shownAddr + "' })");
    }

    function pinWin() {
        if (root.shownAddr !== "")
            Hyprland.dispatch("hl.dsp.window.pin({ window = 'address:" + root.shownAddr + "' })");
    }

    function closeWin() {
        if (root.shownAddr !== "")
            Hyprland.dispatch("hl.dsp.window.close({ window = 'address:" + root.shownAddr + "' })");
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
        else if (kind === "close")
            root.closeWin();
        else if (kind === "action" && index >= 0 && index < root.shownActions.length)
            root.runAction(root.shownActions[index], root.shownRunInTerminal, root.shownWorkDir);
        if (root.taskbar)
            root.taskbar.menuAddr = "";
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
                        color: Colors.surface_container_high
                    }
                }

                Component {
                    id: rowComp

                    Rectangle {
                        width: menuCol.width
                        height: 34
                        radius: height / 2
                        color: rowHover.containsMouse ? Colors.surface_container_high : "transparent"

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
