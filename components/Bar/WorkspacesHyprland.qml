import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services

// Hyprland workspace data for one bar: reads Hyprland's live workspace model
// and projects it into plain `entries` for the compositor-agnostic
// WorkspaceStrip. Every Hyprland-specific rule lives HERE (10-blocks, the
// magic special workspace, roman numerals, spare slots) — the strip knows
// none of it. Loaded only under a Hyprland session (see Workspaces.qml).
Item {
    id: root

    // NOT `required`: a component loaded through `Loader.source` cannot have
    // its required properties initialized (creation fails, item = null), so
    // the geometry comes in as a plain property the Loader binds afterwards.
    property int barHeight: Settings.barHeight
    property var screen: null

    readonly property int magicId: -98
    readonly property int blockSize: 10
    readonly property int minAlive: 2

    implicitWidth: strip.implicitWidth
    implicitHeight: strip.implicitHeight

    // Plain monitor name so `belongs()` never dereferences a live
    // HyprlandMonitor wrapper beyond this one extraction.
    readonly property var hyprMonitor: root.screen ? Hyprland.monitorFor(root.screen) : null
    readonly property string monitorName: root.hyprMonitor ? String(root.hyprMonitor.name) : ""

    property int stateRevision: 0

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

    // Visible workspace of THIS bar's monitor (the pill): `active` in
    // Hyprland's model is "active on its own monitor", so a monitor that does
    // not hold focus still has exactly one.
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

    // Does that visible workspace also hold keyboard focus? Only then is the
    // pill `primary`; a non-focused monitor keeps the same pill in `secondary`.
    function isFocusedWs(id: int): bool {
        const s = root.entry(id);
        if (!s)
            return false;
        if (id === root.magicId)
            return root.focusedId === root.magicId && belongs(s);
        return s.focused;
    }

    // Only visible slots reach the strip; it applies `wide`/`fitLabel`/`intro`
    // so the magic pill keeps its own width and slide-in animation. `active` =
    // this monitor's visible workspace (the one pill), `focused` = it also has
    // keyboard focus (-> `primary`, else `secondary`).
    readonly property var entries: {
        stateRevision;
        const out = [];
        for (const id of root.allIds) {
            if (!root.slotVisible(id))
                continue;
            const magic = id === root.magicId;
            out.push({
                key: id,
                label: magic ? "magic" : root.roman(id),
                active: root.isActive(id),
                focused: root.isFocusedWs(id),
                urgent: false,
                wide: magic,
                fitLabel: magic,
                intro: magic
            });
        }
        return out;
    }

    function activate(id: int) {
        if (id === root.magicId) {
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

    WorkspaceStrip {
        id: strip
        anchors.fill: parent
        barHeight: root.barHeight
        entries: root.entries
        onActivated: (key) => root.activate(key)
    }
}
