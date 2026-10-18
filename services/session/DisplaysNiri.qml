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

    function read(): void {
        if (!liveProc.running)
            liveProc.running = true;
    }

    // `niri msg -j outputs` is an object keyed by output name; `current_mode`
    // indexes `modes` (refresh in mHz). Outputs that are off (or have no mode
    // yet) carry no `logical` block and cannot be laid out — skipped.
    function normalize(obj: var): var {
        const out = [];
        const names = Object.keys(obj || {}).sort();
        for (const name of names) {
            const o = obj[name] || {};
            const l = o.logical;
            if (!l || !l.width)
                continue;
            const modes = [];
            for (const m of o.modes || [])
                modes.push({ width: m.width, height: m.height, refresh_rate: m.refresh_rate / 1000 });
            const cur = (o.modes || [])[o.current_mode] || null;
            out.push({
                name: String(o.name || name),
                description: (String(o.make || "") + " " + String(o.model || "")).trim(),
                make: o.make || "", model: o.model || "", serial: o.serial || "",
                availableModes: modes,
                width: cur ? cur.width : l.width,
                height: cur ? cur.height : l.height,
                refresh: cur ? cur.refresh_rate / 1000 : 60,
                scale: l.scale || 1, x: l.x || 0, y: l.y || 0
            });
        }
        return out;
    }

    function apply(entries: var): void {
        const cmds = [];
        for (const e of entries || []) {
            const name = String(e.name || "");
            // Same name guard as the Hyprland backend: names go into a shell
            // script, so anything unexpected is dropped, never quoted around.
            if (!/^[A-Za-z0-9_.:-]+$/.test(name))
                continue;
            cmds.push("niri msg output " + name + " " + root.modeArg(e));
            cmds.push("niri msg output " + name + " position set -- " + Math.round(e.x) + " " + Math.round(e.y));
            cmds.push("niri msg output " + name + " scale " + root.trimNum(e.scale));
        }
        if (cmds.length === 0)
            return;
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
        command: ["sh", "-c", script]
    }
}
