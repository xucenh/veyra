import QtQuick
import Quickshell.Hyprland
import qs.services

Item {
    id: root

    required property int barHeight
    property var monitor: null

    readonly property int normalSize: Math.round(barHeight * 0.56)
    readonly property int activeWidth: Math.round(barHeight * 0.98)
    readonly property int magicWidth: Math.round(barHeight * 1.3)
    readonly property int gap: Math.max(3, Math.round(normalSize * 0.5))

    readonly property int magicId: -98
    readonly property int blockSize: 10
    readonly property int minAlive: 2

    // Base of this monitor's absolute 10-block, read off live workspaces.
    // smw assigns contiguous 10-blocks (1-10, 11-20, ...), so the lowest
    // id on the monitor reveals its block.
    readonly property int rangeBase: {
        stateRevision;
        let minId = -1;
        for (const ws of Hyprland.workspaces.values) {
            const m = ws.monitor;
            if (!m || String(m.name) !== root.monitorName)
                continue;
            if (ws.id <= 0)
                continue;
            if (minId < 0 || ws.id < minId)
                minId = ws.id;
        }
        if (minId < 0)
            return 1;
        return Math.floor((minId - 1) / blockSize) * blockSize + 1;
    }

    readonly property int occupiedCount: {
        stateRevision;
        let n = 0;
        for (let l = 1; l <= blockSize; l++) {
            const s = root.snapshot[String(root.rangeBase + l - 1)];
            if (s && s.toplevels > 0)
                n++;
        }
        return n;
    }

    // Live slots: occupied + 1 spare, minimum 2. Focused slot included so
    // the bar never hides the workspace the user sits on.
    readonly property int liveCount: {
        stateRevision;
        let live = Math.max(root.minAlive, root.occupiedCount + 1);
        const fw = root.focusedId;
        if (fw >= root.rangeBase && fw < root.rangeBase + root.blockSize)
            live = Math.max(live, fw - root.rangeBase + 1);
        return Math.min(live, root.blockSize);
    }

    // Logical ids 1..liveCount for this monitor, plus magic.
    readonly property var allIds: {
        stateRevision;
        root.rangeBase; root.liveCount;
        const ids = [magicId];
        for (let l = 1; l <= root.liveCount; l++)
            ids.push(l);
        return ids;
    }

    function absId(logical: int): int {
        return root.rangeBase + logical - 1;
    }

    implicitWidth: contentWidth
    implicitHeight: barHeight

    // Animate the container width so siblings laid out after us in the bar
    // (e.g. the media tray) glide instead of snapping when slots are
    // added/removed or the active pill widens. Same duration/curve as the
    // pill slides so the whole train moves together.
    Behavior on implicitWidth {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 240
            easing.type: Easing.OutCubic
        }
    }

    property int stateRevision: 0

    // Measured width of the "magic" label, written by the magic pill's Text
    // item. The magic slot sizes to its label (never smaller than magicWidth)
    // so the text always fits; pill and indicator both go through
    // slotWidthOf, and their width Behaviors animate every change.
    property real magicTextWidth: 0

    // Plain monitor name so `belongs()` never dereferences the live
    // HyprlandMonitor wrapper.
    readonly property string monitorName: monitor ? String(monitor.name) : ""

    // Plain-data snapshot: id -> {focused, active, monitor, toplevels}.
    // Rebuilt only when `stateRevision` bumps (same rule as Taskbar). NEVER
    // read live HyprlandWorkspace/HyprlandMonitor QObjects from pill or
    // indicator bindings: quickshell frees and replaces them while bindings
    // still evaluate (workspace create/destroy during a Hyprland IPC socket
    // read) and touching a stale wrapper segfaults the shell in
    // Qt::endPropertyUpdateGroup (`report sxpkwzmt`: crash right after
    // `createworkspace 7` + the `j/workspaces` socket reply). Wraparound:
    // never hold `ws`/`m` outside this binding; everything below reads the
    // snapshot only.
    readonly property var snapshot: {
        stateRevision;
        const map = {};
        for (const ws of Hyprland.workspaces.values) {
            const m = ws.monitor;
            let toplevels = 0;
            if (ws.toplevels)
                toplevels = ws.toplevels.values.length;
            map[String(ws.id)] = {
                focused: !!ws.focused,
                active: !!ws.active,
                monitor: m ? String(m.name) : "",
                toplevels: toplevels
            };
        }
        return map;
    }

    // Globally focused workspace id, extracted once from the live object.
    readonly property int focusedId: {
        stateRevision;
        const fw = Hyprland.focusedWorkspace;
        return fw ? fw.id : -1;
    }

    function roman(n: int): string {
        const table = ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"];
        return n >= 1 && n <= 10 ? table[n] : String(n);
    }

    function entry(id: int): var {
        if (id === root.magicId)
            return root.snapshot[String(root.magicId)] || null;
        return root.snapshot[String(root.absId(id))] || null;
    }

    function belongs(s: var): bool {
        if (root.monitorName === "")
            return true;
        return s.monitor !== "" && s.monitor === root.monitorName;
    }

    // Every live logical slot renders: occupied + 1 spare, min 2.
    // 3 occupied -> 4 pills. Nonexistent spares render empty.
    function slotVisible(id: int): bool {
        if (id === root.magicId) {
            const s = root.entry(id);
            return s ? belongs(s) : false;
        }
        return true;
    }

    function isActive(id: int): bool {
        const s = root.entry(id);
        if (!s)
            return false;
        if (id === root.magicId) {
            // Quickshell never flags the special workspace `active`, so
            // detect it through the globally focused workspace instead.
            return root.focusedId === root.magicId && belongs(s);
        }
        if (root.monitorName !== "")
            return s.active;
        return s.focused || s.active;
    }

    function slotWidthOf(id: int): int {
        if (id === magicId)
            return Math.max(magicWidth, Math.ceil(magicTextWidth) + 16);
        return isActive(id) ? activeWidth : normalSize;
    }

    function slotX(id: int): real {
        let x = 0;
        for (const other of allIds) {
            if (other === id)
                break;
            if (slotVisible(other))
                x += slotWidthOf(other) + gap;
        }
        return x;
    }

    readonly property int activeId: {
        for (const id of allIds)
            if (slotVisible(id) && isActive(id))
                return id;
        return -1;
    }

    readonly property real contentWidth: {
        let w = 0;
        let any = false;
        for (const id of allIds) {
            if (!slotVisible(id))
                continue;
            w += slotWidthOf(id) + gap;
            any = true;
        }
        return any ? w - gap : 0;
    }

    function activate(id: int) {
        if (id === magicId) {
            if (root.monitorName !== "")
                Hyprland.dispatch("hl.dsp.focus({ monitor = \"" + root.monitorName + "\" })");
            Hyprland.dispatch("hl.dsp.workspace.toggle_special(\"magic\")");
            return;
        }
        // Logical -> absolute for this monitor. Fetch live at click time.
        const abs = root.absId(id);
        const ws = Hyprland.workspaces.values.find(w => w.id === abs);
        if (ws)
            ws.activate();
        else
            Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + abs + "\" })");
    }

    Connections {
        target: Hyprland.toplevels
        function onValuesChanged() {
            root.stateRevision++;
        }
    }

    Connections {
        target: Hyprland.workspaces
        function onValuesChanged() {
            root.stateRevision++;
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            root.stateRevision++;
        }
    }

    Rectangle {
        id: indicator

        visible: root.activeId >= 0
        y: (root.height - height) / 2
        height: root.normalSize
        width: root.activeId >= 0 ? root.slotWidthOf(root.activeId) : 0
        x: root.activeId >= 0 ? root.slotX(root.activeId) : 0
        radius: height / 2
        color: Colors.primary

        Behavior on x {
            enabled: Settings.animationsEnabled
            NumberAnimation {
                duration: 240
                easing.type: Easing.OutCubic
            }
        }
        Behavior on width {
            enabled: Settings.animationsEnabled
            NumberAnimation {
                duration: 220
                easing.type: Easing.OutCubic
            }
        }
    }

    Repeater {
        model: root.allIds.length

        Rectangle {
            id: pill

            required property int index

            readonly property int wsId: root.allIds[index]
            readonly property bool isMagic: wsId === root.magicId
            readonly property bool active: root.isActive(wsId)

            property bool animating: true
            property real introOffset: 0

            visible: root.slotVisible(wsId)
            width: root.slotWidthOf(wsId)
            height: root.normalSize
            y: (root.height - height) / 2
            x: root.slotX(wsId)
            radius: height / 2
            color: "transparent"

            transform: Translate {
                x: pill.introOffset

                Behavior on x {
                    enabled: (pill.animating) && Settings.animationsEnabled
                    NumberAnimation {
                        duration: 240
                        easing.type: Easing.OutCubic
                    }
                }
            }

            function resetIntro(instant: bool) {
                pill.animating = false;
                pill.introOffset = -(root.slotWidthOf(root.magicId) + root.gap);
                if (!instant) {
                    Qt.callLater(() => {
                        pill.animating = true;
                        pill.introOffset = 0;
                    });
                }
            }

            onVisibleChanged: {
                if (!isMagic)
                    return;
                if (visible)
                    pill.resetIntro(false);
                else
                    pill.resetIntro(true);
            }

            Component.onCompleted: {
                if (isMagic)
                    pill.resetIntro(!visible);
            }

            Behavior on x {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on width {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 220
                    easing.type: Easing.OutCubic
                }
            }

            Text {
                anchors.centerIn: parent
                text: pill.isMagic ? "magic" : root.roman(pill.wsId)
                color: pill.active ? Colors.on_primary : Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.normalSize * 0.72 * Settings.fontScale)
                font.bold: pill.active

                onImplicitWidthChanged: {
                    if (pill.isMagic)
                        root.magicTextWidth = implicitWidth;
                }
                Component.onCompleted: {
                    if (pill.isMagic)
                        root.magicTextWidth = implicitWidth;
                }

                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation {
                        duration: 220
                        easing.type: Easing.InOutQuad
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.activate(pill.wsId)
            }
        }
    }
}
