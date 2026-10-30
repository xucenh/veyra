import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services

// Taskbar backend for a Hyprland session: plain-data window snapshot + action
// verbs for one bar. Loaded by Taskbar.qml through a gated string-URL Loader,
// so a niri session never compiles or loads the Hyprland plugin.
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
// Signal-driven only: every refresh is answered from a signal handler.
// Same-workspace swaps (SUPER+SHIFT+H/L/K/J, brackets) emit zero Hyprland
// IPC events, so the move keybinds in hyprland.lua call
// `qs ipc call taskbar layoutsync` right after the dispatch — that IPC
// arrival IS the event, no timer or poll anywhere.
QtObject {
    id: root

    // Set by Taskbar.qml. Plain props, never `required`: a Loader.source
    // component cannot be seeded with required properties (creation fails
    // with status Error and a null item).
    property var screen: null

    readonly property bool canFloat: true
    readonly property bool canPin: true

    property int stateRevision: 0

    readonly property var monitor: screen ? Hyprland.monitorFor(screen) : null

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
    // (key/geometry/state/title/icon/actions) — NEVER the live `tl` or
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
                key: root.addrOf(tl),
                x: +at[0] || 0,
                y: +at[1] || 0,
                f: +(o.focusHistoryID ?? o.focusHistoryId ?? 0) || 0,
                icon: root.iconOf(tl),
                active: !!tl.activated,
                urgent: !!tl.urgent,
                // Quickshell's toplevel wrapper has no pid property, but its
                // raw client object does: `hyprctl clients -j` ships
                // `pid` per client and `lastIpcObject` is that same object
                // untouched. Zero when the field is missing (old Hyprland), and
                // then the split-tunnel row hides itself.
                pid: +(o.pid ?? 0) || 0,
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
            || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
        return out;
    }

    function focusKey(key: string): void {
        if (key !== "")
            Hyprland.dispatch('hl.dsp.focus({ window = "address:' + key + '" })');
    }

    function closeKey(key: string): void {
        if (key !== "")
            Hyprland.dispatch("hl.dsp.window.close({ window = 'address:" + key + "' })");
    }

    function floatKey(key: string): void {
        if (key !== "")
            Hyprland.dispatch("hl.dsp.window.float({ action = 'toggle', window = 'address:" + key + "' })");
    }

    function pinKey(key: string): void {
        if (key !== "")
            Hyprland.dispatch("hl.dsp.window.pin({ window = 'address:" + key + "' })");
    }

    // One socket roundtrip per layout-affecting Hyprland event. Title changes
    // carry no geometry, so they only bump the revision. Intra-workspace swaps
    // emit no Hyprland event, so hyprland.lua sends `qs ipc call taskbar
    // layoutsync` (handler in shell.qml) after each swap. `refreshToplevels()`
    // answers async: fresh `at` lands through `onLastIpcObjectChanged` below.

    property Connections rawConn: Connections {
        target: Hyprland
        function onRawEvent(event) {
            root.stateRevision++;
            if (event.name !== "windowtitle" && event.name !== "windowtitlev2")
                Hyprland.refreshToplevels();
        }
    }

    property Connections topLevelConn: Connections {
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
    property Instantiator toplevelListeners: Instantiator {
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

    property Connections workspaceConn: Connections {
        target: Hyprland.workspaces
        function onValuesChanged() {
            root.stateRevision++;
        }
    }

    property Connections entryConn: Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            root.stateRevision++;
        }
    }

    Component.onCompleted: Hyprland.refreshToplevels()
}
