import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.services

// Hyprland session backend for `Session.ops`. Loaded ONLY under a Hyprland
// session (Session.qml's string-URL Loader), so `Quickshell.Hyprland` — the
// module and its plugin library — is never loaded in a niri session.
//
// Everything a compositor-agnostic consumer used to reach for on the Hyprland
// singleton directly lives here: focused output, keyboard layout, monitor
// hotplug, and the window lookup/focus verbs. Windows are exposed as opaque
// string keys (toplevel addresses) and NEVER as live `HyprlandToplevel`
// wrappers — those are freed by the C++ side while our bindings still
// evaluate (the segfault class documented in Taskbar/Workspaces).
Item {
    id: root

    // ---- focus / monitors --------------------------------------------------

    readonly property string focusedOutputName: Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name) : ""

    // Output name / buffer scale for a quickshell screen (grim `-o`, bar
    // identity). Reads through the Hyprland monitor wrapper, falling back to
    // the screen itself when the monitor is not resolved (0.3.2 has no
    // `name` on the wrapper in some builds).
    function outputNameFor(screen: var): string {
        const mon = screen ? Hyprland.monitorFor(screen) : null;
        if (mon && mon.name)
            return String(mon.name);
        return screen ? String(screen.name) : "";
    }

    function outputScaleFor(screen: var): real {
        const mon = screen ? Hyprland.monitorFor(screen) : null;
        if (mon && mon.scale)
            return mon.scale;
        return screen && screen.devicePixelRatio ? screen.devicePixelRatio : 1;
    }

    // Monitor added/removed (Displays re-reads its rows on this).
    // `added` = monitor added (true) vs removed (false).
    signal monitorsChanged(added: bool)

    // ---- keyboard layout ---------------------------------------------------

    // Raw active keymap, e.g. "English (US)" / "Persian". Mapped to a short
    // code by services/KeyboardLayout.qml.
    property string keyboardLayoutName: ""
    property string keyboardDevice: ""
    property bool keyboardReady: false

    Process {
        id: kbProc
        command: ["hyprctl", "devices", "-j"]
        stdout: StdioCollector {
            onStreamFinished: root.applyLayout(this.text)
        }
    }

    Process {
        id: switchProc
        command: ["hyprctl", "switchxkblayout", root.keyboardDevice, "next"]
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "activelayout") {
                if (!kbProc.running)
                    kbProc.running = true;
            } else if (event.name === "monitoradded" || event.name === "monitorremoved") {
                root.monitorsChanged(event.name === "monitoradded");
            } else if (event.name === "configreloaded") {
                // Every runtime value HyprLook pushes through `hyprctl eval` is
                // forgotten when Hyprland re-reads hyprland.lua (`hyprctl
                // reload`, a config edit). Re-push immediately.
                HyprLook.schedule();
            }
        }
    }

    Component.onCompleted: root.refreshLayout()

    function refreshLayout(): void {
        if (!kbProc.running && !root.keyboardReady)
            kbProc.running = true;
    }

    function cycleLayout(): void {
        if (root.keyboardDevice !== "" && !switchProc.running)
            switchProc.running = true;
    }

    function applyLayout(json: string): void {
        try {
            const devs = JSON.parse(json).keyboards || [];
            let kb = null;
            for (const k of devs) {
                if (k.main) {
                    kb = k;
                    break;
                }
            }
            if (!kb && devs.length > 0)
                kb = devs[0];
            if (!kb)
                return;
            if (kb.name)
                root.keyboardDevice = String(kb.name);
            root.keyboardLayoutName = String(kb.active_keymap || kb.layout || "");
            root.keyboardReady = true;
        } catch (e) {
        }
    }

    // ---- windows -----------------------------------------------------------

    // Opaque keys (Hyprland addresses) of every toplevel whose WM class is one
    // of `names` (already-lowercased candidates from the caller). Plain
    // strings only.
    function windowKeys(names: var): var {
        const out = [];
        const cands = names || [];
        if (cands.length === 0)
            return out;
        for (const t of Hyprland.toplevels.values) {
            const info = t.lastIpcObject || {};
            const cls = String(info.class || info.initialClass || "").toLowerCase();
            let addr = String(info.address || "");
            if (addr !== "" && !addr.startsWith("0x"))
                addr = "0x" + addr;
            if (cls !== "" && addr !== "" && cands.indexOf(cls) !== -1 && out.indexOf(addr) === -1)
                out.push(addr);
        }
        return out;
    }

    // Focus the first window matching any of `names`; false when none is open.
    function focusByNames(names: var): bool {
        const keys = root.windowKeys(names);
        if (keys.length === 0)
            return false;
        root.focusKey(keys[0]);
        return true;
    }

    function focusKey(key: string): void {
        if (key)
            Hyprland.dispatch('hl.dsp.focus({ window = "address:' + key + '" })');
    }

    // Swap/move dispatches emit no Hyprland event, so `hyprland.lua` calls
    // `qs ipc call taskbar layoutsync` right after them; that handler routes
    // here. The Taskbar backend also refreshes on events, niri never needs it.
    function refreshWindows(): void {
        Hyprland.refreshToplevels();
    }
}
