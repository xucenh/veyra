import QtQuick
import Quickshell.Io

// Hyprland display backend for `Displays`. Loaded ONLY under a Hyprland
// session (Displays.qml's string-URL Loader), so a niri session never compiles
// this file's content — the mirror of services/session/DisplaysNiri.qml.
//
// Pure CLI adapter, no `Quickshell.Hyprland` import: the hyprctl calls below
// are the same ones the compositor-agnostic facade used before the split.
// `read()` pushes normalized plain data back through `displays.setLive()`;
// `apply()` receives plain draft entries and never touches QML state.
Item {
    id: root

    // set by the facade's Loader (plain property, never `required`: this file
    // is reached through `Loader.source`).
    property var displays: null

    readonly property bool supported: true
    readonly property bool busy: liveProc.running

    function modeStr(e: var): string {
        return e.width + "x" + e.height + "@" + root.fmtHz(e.refresh);
    }

    function fmtHz(hz: real): string {
        return parseFloat(Number(hz).toFixed(2)).toString();
    }

    function trimNum(v: real): string {
        return parseFloat(Number(v).toFixed(3)).toString();
    }

    function validName(name: string): bool {
        return /^[A-Za-z0-9_.:-]+$/.test(name);
    }

    function read(): void {
        if (!liveProc.running)
            liveProc.running = true;
    }

    // hyprctl monitor objects -> the one shape the facade's `merge()` knows.
    function normalize(arr: var): var {
        const out = [];
        for (const m of arr || []) {
            out.push({
                name: String(m.name || ""),
                description: String(m.description || ""),
                make: m.make || "", model: m.model || "", serial: m.serial || "",
                availableModes: m.availableModes || [],
                width: m.width, height: m.height,
                refresh: m.refreshRate, scale: m.scale,
                x: m.x, y: m.y
            });
        }
        return out;
    }

    // Lua-migrated Hyprland: monitors apply via `hyprctl eval hl.monitor({...})`
    // (matches the hl.monitor blocks in hyprland.lua). `keyword monitor` is dead.
    function monitorChunk(e: var): string {
        return "hl.monitor({ output = \"" + e.name + "\", mode = \"" + root.modeStr(e) + "\", position = \"" + e.x + "x" + e.y + "\", scale = \"" + root.trimNum(e.scale) + "\" })";
    }

    function apply(entries: var): void {
        const cmds = [];
        for (const e of entries || []) {
            if (root.validName(String(e.name || "")))
                cmds.push("hyprctl eval '" + root.monitorChunk(e) + "'");
        }
        if (cmds.length === 0)
            return;
        applyProc.script = cmds.join(";");
        applyProc.running = true;
    }

    Process {
        id: liveProc
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let arr = [];
                try {
                    arr = JSON.parse(this.text);
                } catch (e) {
                    arr = [];
                }
                if (root.displays)
                    root.displays.setLive(root.normalize(arr));
            }
        }
    }

    Process {
        id: applyProc
        property string script: ""
        command: ["sh", "-c", script]
    }
}
