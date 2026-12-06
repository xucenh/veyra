import QtQuick
import Quickshell.Io

// niri display backend for `Displays`. Loaded ONLY under a niri session
// (Displays.qml's string-URL Loader); a Hyprland session never compiles it.
//
// Pure CLI adapter, no `Niri` plugin import: `niri msg -j outputs` for state
// and `niri msg output <name> …` for changes. Those runtime overrides are
// TEMPORARY in niri (nothing is written to config.kdl), so the facade's
// quickshell.db row + the boot-time re-apply are what make them stick:
//   mode         `niri msg output <name> mode 1920x1080@144.003` — niri matches
//                its OWN mode list, and a rounded refresh matches NOTHING
//                (verified: `@144` on a 144.003 Hz mode is silently ignored,
//                `@144.003` applies), hence `modeArg()` resolves the exact
//                refresh from the entry's mode list.
//   custom-mode  `niri msg output <name> custom-mode 1600x900@60` — the runtime
//                form of `mode custom=true "1600x900@60"`, for resolutions the
//                panel synthesizes (same-aspect variants) that the output does
//                not natively offer.
//   position     `niri msg output <name> position set -- <x> <y>`  (`--` needed
//                for the negative coords the centered default monitor uses)
//   scale        `niri msg output <name> scale 1.5`
Item {
    id: root

    property var displays: null

    readonly property bool supported: true
    readonly property bool busy: liveProc.running

    // The `mode`/`custom-mode` argument for one draft entry.
    // Native resolution -> `mode` with the EXACT refresh of the closest
    // available mode: niri matches against its own list and a rounded refresh
    // matches nothing (`@60` leaves a 60.004 Hz mode untouched, silently —
    // verified; `@60.004` applies). Resolution absent from the list (the
    // panel's synthetic same-aspect variants, e.g. 1600x900 on a 1920x1080
    // panel) -> `custom-mode`, niri's runtime form of
    // `mode custom=true "1600x900@60"` (verified: applies and reports
    // `is_custom_mode: true`).
    function modeArg(e: var): string {
        const res = e.width + "x" + e.height;
        let best = null, bestD = 1e9;
        for (const m of e.modes || []) {
            if (!m || Number(m.w) !== Number(e.width) || Number(m.h) !== Number(e.height))
                continue;
            const d = Math.abs(Number(m.hz) - Number(e.refresh));
            if (d < bestD) {
                bestD = d;
                best = m;
            }
        }
        if (best)
            return "mode " + res + "@" + root.trimNum(best.hz);
        return "custom-mode " + res + "@" + root.trimNum(e.refresh);
    }

    function trimNum(v: real): string {
        return parseFloat(Number(v).toFixed(3)).toString();
    }

    // Draft entries carry the Hyprland-style transform id; niri's CLI and
    // JSON spell them by name ("Normal"…"Flipped270").
    readonly property var transformNames: ["normal", "90", "180", "270",
        "flipped", "flipped-90", "flipped-180", "flipped-270"]

    function transformName(t: var): string {
        const i = Math.max(0, Math.min(7, Number(t) || 0));
        return root.transformNames[i];
    }

    function transformIndex(t: var): int {
        switch (String(t || "Normal")) {
        case "90": return 1;
        case "180": return 2;
        case "270": return 3;
        case "Flipped": return 4;
        case "Flipped90": return 5;
        case "Flipped180": return 6;
        case "Flipped270": return 7;
        default: return 0;
        }
    }

    function read(): void {
        if (!liveProc.running)
            liveProc.running = true;
    }

    // `niri msg -j outputs` is an object keyed by output name; `current_mode`
    // indexes `modes` (refresh in mHz). A turned-off output reports
    // `current_mode: null` and `logical: null` (verified) with its mode list
    // intact, so it is emitted with `enabled: false` and no geometry; the
    // facade keeps its previous layout and the panel draws it dimmed in place.
    // An output that has a mode but no logical block is mid-hotplug: skipped.
    function normalize(obj: var): var {
        const out = [];
        const names = Object.keys(obj || {}).sort();
        for (const name of names) {
            const o = obj[name] || {};
            const l = o.logical;
            const modes = [];
            for (const m of o.modes || [])
                modes.push({ width: m.width, height: m.height, refresh_rate: m.refresh_rate / 1000 });
            const cur = (o.modes || [])[o.current_mode] || null;
            const enabled = o.current_mode !== null && o.current_mode !== undefined
                && l !== null && l !== undefined && l.width > 0;
            if (!enabled && cur)
                continue;
            out.push({
                name: String(o.name || name),
                description: (String(o.make || "") + " " + String(o.model || "")).trim(),
                make: o.make || "", model: o.model || "", serial: o.serial || "",
                availableModes: modes,
                enabled: enabled,
                width: enabled ? cur.width : 0,
                height: enabled ? cur.height : 0,
                refresh: enabled ? cur.refresh_rate / 1000 : 60,
                scale: enabled ? (l.scale || 1) : 1,
                transform: enabled ? root.transformIndex(l.transform) : 0,
                x: enabled ? (l.x || 0) : 0,
                y: enabled ? (l.y || 0) : 0
            });
        }
        return out;
    }

    function validName(name: string): bool {
        return /^[A-Za-z0-9_.:-]+$/.test(name);
    }

    // mode + transform + position + scale for one entry. Transform goes before
    // position: 90°/270° swap the logical axes, and niri clamps later positions
    // into the layout of the current mode/transform otherwise.
    function layoutCmds(e: var): var {
        return [
            "niri msg output " + e.name + " " + root.modeArg(e),
            "niri msg output " + e.name + " transform " + root.transformName(e.transform),
            "niri msg output " + e.name + " position set -- " + Math.round(e.x) + " " + Math.round(e.y),
            "niri msg output " + e.name + " scale " + root.trimNum(e.scale)
        ];
    }

    function apply(entries: var): void {
        const cmds = [];
        for (const e of entries || []) {
            // Same name guard as the Hyprland backend: names go into a shell
            // script, so anything unexpected is dropped, never quoted around.
            if (!root.validName(String(e.name || "")))
                continue;
            for (const c of root.layoutCmds(e))
                cmds.push(c);
        }
        root.run(cmds);
    }

    // Layout commands are silent no-ops on an output that is off, so `on`
    // comes first and the entry's own mode/position/scale after it.
    function enable(e: var): void {
        if (!root.validName(String(e.name || "")))
            return;
        // An output whose mode list was empty has no layout to restore (the
        // facade reports 0 width): plain `on` is the only valid command.
        const on = ["niri msg output " + e.name + " on"];
        root.run(Number(e.width) > 0 ? on.concat(root.layoutCmds(e)) : on, true);
    }

    // `off` needs no layout: the facade marks the entry `enabled: false` on the
    // output event that follows, and `enable()` restores it whole.
    function disable(e: var): void {
        if (!root.validName(String(e.name || "")))
            return;
        root.run(["niri msg output " + e.name + " off"], true);
    }

    // `resync` re-reads the outputs once the commands finish, so the panel
    // reflects an on/off even on a compositor that emits no event for it.
    function run(cmds: var, resync: bool): void {
        if (cmds.length === 0)
            return;
        applyProc.resync = resync === true;
        applyProc.script = cmds.join("; ");
        applyProc.running = true;
    }

    Process {
        id: liveProc
        command: ["niri", "msg", "-j", "outputs"]
        stdout: StdioCollector {
            onStreamFinished: {
                let obj = {};
                try {
                    obj = JSON.parse(this.text);
                } catch (e) {
                    obj = {};
                }
                if (root.displays)
                    root.displays.setLive(root.normalize(obj));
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
