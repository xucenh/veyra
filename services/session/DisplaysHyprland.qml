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
    // `hyprctl monitors all` lists turned-off monitors too, flagged
    // `disabled: true`; they have no live geometry, so they carry the stored
    // (or native) numbers and `enabled: false`, and the panel draws them dimmed
    // in place with the same toggle turning them back on.
    function normalize(arr: var): var {
        const out = [];
        for (const m of arr || []) {
            const enabled = m.disabled !== true;
            out.push({
                name: String(m.name || ""),
                description: String(m.description || ""),
                make: m.make || "", model: m.model || "", serial: m.serial || "",
                availableModes: m.availableModes || [],
                enabled: enabled,
                width: m.width, height: m.height,
                refresh: m.refreshRate, scale: m.scale,
                transform: Number(m.transform) || 0,
                x: m.x, y: m.y
            });
        }
        return out;
    }

    // Lua-migrated Hyprland: monitors apply via `hyprctl eval hl.monitor({...})`
    // (matches the hl.monitor blocks in hyprland.lua). `keyword monitor` is dead.
    // `disabled` is the one field that toggles an output on/off; a disabled
    // monitor takes no mode/position, so those chunks leave it out.
    function monitorChunk(e: var, disabled: bool): string {
        // `disabled` is always written, false included: monitor rules are
        // cumulative, so an earlier `disabled = true` would otherwise keep
        // the output off after a turn-on.
        if (disabled)
            return "hl.monitor({ output = \"" + e.name + "\", disabled = true })";
        return "hl.monitor({ output = \"" + e.name + "\", disabled = false, mode = \"" + root.modeStr(e) + "\", position = \"" + e.x + "x" + e.y + "\", scale = \"" + root.trimNum(e.scale) + "\", transform = " + (Number(e.transform) || 0) + " })";
    }

    function apply(entries: var): void {
        const cmds = [];
        for (const e of entries || []) {
            if (root.validName(String(e.name || "")))
                cmds.push("hyprctl eval '" + root.monitorChunk(e, false) + "'");
        }
        root.run(cmds);
    }

    // Same chunk shape with `disabled = false`: Hyprland needs the whole
    // definition back, so the stored mode/position/scale go with it.
    function enable(e: var): void {
        if (!root.validName(String(e.name || "")))
            return;
        // No known mode (empty mode list while off): let Hyprland pick its own
        // default instead of writing a 0x0 mode.
        const chunk = Number(e.width) > 0
            ? root.monitorChunk(e, false)
            : "hl.monitor({ output = \"" + e.name + "\", disabled = false })";
        root.run(["hyprctl eval '" + chunk + "'"], true);
    }

    function disable(e: var): void {
        if (!root.validName(String(e.name || "")))
            return;
        root.run(["hyprctl eval '" + root.monitorChunk(e, true) + "'"], true);
    }

    // `resync` re-reads the monitors once the commands finish, so the panel
    // reflects an on/off even if the monitor event races the reconfiguration.
    function run(cmds: var, resync: bool): void {
        if (cmds.length === 0)
            return;
        applyProc.resync = resync === true;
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
        property bool resync: false
        command: ["sh", "-c", script]
        onRunningChanged: {
            if (running || !applyProc.resync)
                return;
            applyProc.resync = false;
            if (root.displays)
                root.displays.refresh(false);
        }
    }
}
