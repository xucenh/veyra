pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Display manager state. Source of truth for connected monitors is
// `hyprctl monitors all -j`; persisted overrides live in quickshell.db
// (`displays` table, keyed by make|model|serial). The panel edits `draft`;
// Save writes DB + live-applies via `hyprctl keyword monitor`. Boot and
// hotplug auto-apply known rows. Coordinates are Hyprland layout px
// (negative allowed); panel center = 0,0 and the default monitor's center
// pixel sits at 0,0, i.e. its top-left is (-w/2,-h/2) of logical size.
Singleton {
    id: root

    readonly property string dbPath: Quickshell.env("HOME") + "/.config/quickshell/quickshell.db"

    property var db: ({})
    property var live: []
    property var draft: []
    property string selectedKey: ""
    property string defaultKey: ""
    property bool ready: false
    property bool dirty: false

    // Bumped on every draft mutation so delegates re-evaluate plain-object fields.
    property int revision: 0

    property bool _firstBoot: true
    property bool _autoApply: false
    property bool _pendingRefresh: false

    readonly property var scaleSteps: ["0.50", "0.75", "0.80", "1.00", "1.20", "1.25", "1.50", "1.75", "2.00"]

    function keyFor(m): string {
        return (m.make || "") + "|" + (m.model || "") + "|" + (m.serial || "");
    }

    function fmtHz(hz: real): string {
        return parseFloat(Number(hz).toFixed(2)).toString();
    }

    function trimNum(v: real): string {
        return parseFloat(Number(v).toFixed(3)).toString();
    }

    function esc(s: string): string {
        return String(s ?? "").replace(/'/g, "''");
    }

    function logical(e): var {
        return { w: e.width / e.scale, h: e.height / e.scale };
    }

    function centerPos(e): var {
        const l = root.logical(e);
        return { x: Math.round(-l.w / 2), y: Math.round(-l.h / 2) };
    }

    function parseModes(modes: var): var {
        const out = [];
        for (const m of modes || []) {
            const mt = /(\d+)x(\d+)@([\d.]+)Hz/.exec(String(m));
            if (mt)
                out.push({ w: parseInt(mt[1]), h: parseInt(mt[2]), hz: parseFloat(mt[3]) });
        }
        return out;
    }

    function resListOf(modes: var): var {
        // Native modes + synthetic same-aspect variants capped by panel max.
        // e.g. a 1920x1080 panel also offers 1600x900/1366x768/1280x720.
        const presets = [
            { ratio: 16 / 9, list: ["7680x4320", "5120x2880", "3840x2160", "2560x1440", "1920x1080", "1600x900", "1366x768", "1280x720"] },
            { ratio: 16 / 10, list: ["2560x1600", "1920x1200", "1680x1050", "1440x900", "1280x800"] },
            { ratio: 21 / 9, list: ["5120x2160", "3440x1440", "2560x1080"] },
            { ratio: 32 / 9, list: ["5120x1440", "3840x1080"] },
            { ratio: 3 / 2, list: ["3000x2000", "2256x1504", "1920x1280", "1440x960"] },
            { ratio: 4 / 3, list: ["2048x1536", "1600x1200", "1400x1050", "1280x960", "1024x768", "800x600"] },
            { ratio: 5 / 4, list: ["1280x1024"] }
        ];
        let maxW = 0, maxH = 0;
        for (const m of modes || []) {
            maxW = Math.max(maxW, m.w);
            maxH = Math.max(maxH, m.h);
        }
        const seen = {}, out = [];
        const add = (w, h) => {
            const k = w + "x" + h;
            if (!seen[k]) {
                seen[k] = true;
                out.push({ key: k, area: w * h });
            }
        };
        for (const m of modes || [])
            add(m.w, m.h);
        // Aspects present on this panel (nearest bucket within tolerance,
        // so 1366x768 still counts as 16:9).
        const has = presets.map(() => false);
        for (const m of modes || []) {
            const r = m.w / m.h;
            let best = -1, bestD = 0.08;
            for (let i = 0; i < presets.length; i++) {
                const d = Math.abs(r - presets[i].ratio);
                if (d < bestD) {
                    bestD = d;
                    best = i;
                }
            }
            if (best >= 0)
                has[best] = true;
        }
        for (let i = 0; i < presets.length; i++) {
            if (!has[i])
                continue;
            for (const p of presets[i].list) {
                const mt = /(\d+)x(\d+)/.exec(p);
                const w = parseInt(mt[1]), h = parseInt(mt[2]);
                // ponytail: dimension cap only; a pixel-clock (w*h*hz) cap
                // would be stricter if fake modes ever fail to apply.
                if (w <= maxW && h <= maxH)
                    add(w, h);
            }
        }
        out.sort((a, b) => b.area - a.area);
        return out.map(o => o.key);
    }

    function hzListOf(modes: var): var {
        const seen = {}, out = [];
        for (const m of modes) {
            const k = root.fmtHz(m.hz);
            if (!seen[k]) {
                seen[k] = true;
                out.push({ key: k, hz: m.hz });
            }
        }
        out.sort((a, b) => b.hz - a.hz);
        return out.map(o => o.key);
    }

    function selected(): var {
        for (const e of root.draft)
            if (e.key === root.selectedKey)
                return e;
        return null;
    }

    function byKey(key: string): var {
        for (const e of root.draft)
            if (e.key === key)
                return e;
        return null;
    }

    function select(key: string): void {
        root.selectedKey = key;
    }

    function setRes(key: string, res: string): void {
        const e = root.byKey(key);
        const mt = /(\d+)x(\d+)/.exec(res);
        if (!e || !mt)
            return;
        e.width = parseInt(mt[1]);
        e.height = parseInt(mt[2]);
        if (e.isDefault) {
            const p = root.centerPos(e);
            e.x = p.x;
            e.y = p.y;
        }
        root.dirty = true;
        root.revision++;
    }

    function setHz(key: string, hz: real): void {
        const e = root.byKey(key);
        if (!e || !(hz > 0))
            return;
        e.refresh = hz;
        root.dirty = true;
        root.revision++;
    }

    function setScale(key: string, s: real): void {
        const e = root.byKey(key);
        if (!e)
            return;
        e.scale = Math.max(0.5, Math.min(2.0, s));
        if (e.isDefault) {
            const p = root.centerPos(e);
            e.x = p.x;
            e.y = p.y;
        }
        root.dirty = true;
        root.revision++;
    }

    // Default monitor is locked to the center; moves on it are ignored.
    function moveMonitor(key: string, x: real, y: real): void {
        const e = root.byKey(key);
        if (!e || e.isDefault)
            return;
        e.x = Math.round(x);
        e.y = Math.round(y);
        root.dirty = true;
        root.revision++;
    }

    function setDefault(key: string): void {
        if (!root.byKey(key) || root.defaultKey === key)
            return;
        root.defaultKey = key;
        for (const e of root.draft) {
            e.isDefault = (e.key === key);
            if (e.isDefault) {
                const p = root.centerPos(e);
                e.x = p.x;
                e.y = p.y;
            }
        }
        root.dirty = true;
        root.revision++;
    }

    function modeStr(e: var): string {
        return e.width + "x" + e.height + "@" + root.fmtHz(e.refresh);
    }

    function validName(name: string): bool {
        return /^[A-Za-z0-9_.:-]+$/.test(name);
    }

    // Lua-migrated Hyprland: monitors apply via `hyprctl eval hl.monitor({...})`
    // (matches the hl.monitor blocks in hyprland.lua). `keyword monitor` is dead.
    function monitorChunk(e: var): string {
        return "hl.monitor({ output = \"" + e.name + "\", mode = \"" + root.modeStr(e) + "\", position = \"" + e.x + "x" + e.y + "\", scale = \"" + root.trimNum(e.scale) + "\" })";
    }

    function applyEntries(entries: var): void {
        const cmds = [];
        for (const e of entries) {
            if (root.validName(e.name))
                cmds.push("hyprctl eval '" + root.monitorChunk(e) + "'");
        }
        if (cmds.length === 0)
            return;
        applyProc.script = cmds.join(";");
        applyProc.running = true;
    }

    // Boot/hotplug path: apply stored rows for connected monitors only.
    function applyDbRows(): void {
        const entries = [];
        for (const e of root.draft)
            if (root.db[e.key])
                entries.push(e);
        root.applyEntries(entries);
    }

    // Hyprland-only backend (`hyprctl monitors` + `hyprctl eval hl.monitor`).
    // Other sessions report unsupported: no hyprctl polling, and the panel
    // closes itself instead of showing a dead canvas.
    readonly property bool supported: !Session.isNiri

    function saveAll(): void {
        if (root.draft.length === 0)
            return;
        const ts = Math.floor(Date.now() / 1000);
        const stmts = [];
        for (const e of root.draft) {
            root.db[e.key] = {
                name: e.name, description: e.description,
                make: e.make, model: e.model, serial: e.serial,
                width: e.width, height: e.height, refresh: e.refresh, scale: e.scale,
                x: e.x, y: e.y, is_default: e.isDefault ? 1 : 0
            };
            stmts.push("INSERT OR REPLACE INTO displays (key,name,description,make,model,serial,width,height,refresh,scale,x,y,is_default,updated_at) VALUES ('"
                + root.esc(e.key) + "','" + root.esc(e.name) + "','" + root.esc(e.description) + "','" + root.esc(e.make) + "','" + root.esc(e.model) + "','" + root.esc(e.serial) + "',"
                + e.width + "," + e.height + "," + e.refresh + "," + e.scale + "," + e.x + "," + e.y + "," + (e.isDefault ? 1 : 0) + "," + ts + ");");
        }
        writeProc.sql = stmts.join("");
        writeProc.running = true;
        root.applyEntries(root.draft);
        root.dirty = false;
        root.revision++;
    }

    function resetDraft(): void {
        root.merge(false);
    }

    function merge(autoApply: bool): void {
        const out = [];
        for (const m of root.live) {
            const key = root.keyFor(m);
            const row = root.db[key];
            const modes = root.parseModes(m.availableModes);
            out.push({
                key: key, name: m.name, description: m.description,
                make: m.make || "", model: m.model || "", serial: m.serial || "",
                width: row ? row.width : m.width,
                height: row ? row.height : m.height,
                refresh: row ? row.refresh : m.refreshRate,
                scale: row ? row.scale : m.scale,
                x: row ? row.x : m.x, y: row ? row.y : m.y,
                modes: modes, resList: root.resListOf(modes), hzList: root.hzListOf(modes), scaleList: root.scaleSteps,
                isDefault: false            });
        }
        let dk = "";
        for (const e of out) {
            const r = root.db[e.key];
            if (r && r.is_default) {
                dk = e.key;
                break;
            }
        }
        if (!dk || !out.some(e => e.key === dk)) {
            const edp = out.find(e => e.name === "eDP-1");
            if (edp)
                dk = edp.key;
            else if (Session.focusedOutputName !== "") {
                const f = out.find(e => e.name === Session.focusedOutputName);
                dk = f ? f.key : (out.length > 0 ? out[0].key : "");
            } else
                dk = out.length > 0 ? out[0].key : "";
        }
        root.defaultKey = dk;
        for (const e of out) {
            e.isDefault = (e.key === dk);
            if (e.isDefault) {
                const p = root.centerPos(e);
                e.x = p.x;
                e.y = p.y;
            }
        }
        root.draft = out;
        if (!out.some(e => e.key === root.selectedKey))
            root.selectedKey = dk || (out.length > 0 ? out[0].key : "");
        root.dirty = false;
        root.ready = true;
        root.revision++;
        if (autoApply)
            root.applyDbRows();
    }

    function refresh(autoApply: bool): void {
        if (!root.supported)
            return;
        if (liveProc.running) {
            root._autoApply = root._autoApply || autoApply;
            root._pendingRefresh = true;
            return;
        }
        root._autoApply = autoApply;
        liveProc.running = true;
    }

    Component.onCompleted: schemaProc.running = true

    Connections {
        target: Session.ops
        // `added` mirrors Hyprland's monitoradded/monitorremoved: a known row
        // is auto-applyable on plug-in, never on unplug.
        function onMonitorsChanged(added: bool): void {
            root.refresh(added);
        }
    }

    Process {
        id: schemaProc
        command: ["sqlite3", root.dbPath, "CREATE TABLE IF NOT EXISTS displays(key TEXT PRIMARY KEY,name TEXT,description TEXT,make TEXT,model TEXT,serial TEXT,width INTEGER,height INTEGER,refresh REAL,scale REAL,x INTEGER,y INTEGER,is_default INTEGER,updated_at INTEGER);"]
        onExited: exitCode => {
            loadProc.running = true;
        }
    }

    Process {
        id: loadProc
        command: ["sqlite3", "-json", root.dbPath, "SELECT key,name,description,make,model,serial,width,height,refresh,scale,x,y,is_default FROM displays;"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = this.text.trim();
                const rows = t === "" ? [] : JSON.parse(t);
                const map = {};
                for (const r of rows)
                    map[r.key] = r;
                root.db = map;
                root._autoApply = root._firstBoot;
                root._firstBoot = false;
                liveProc.running = true;
            }
        }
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
                root.live = arr;
                root.merge(root._autoApply);
                root._autoApply = false;
                if (root._pendingRefresh) {
                    root._pendingRefresh = false;
                    root.refresh(false);
                }
            }
        }
    }

    Process {
        id: writeProc
        property string sql: ""
        command: ["sqlite3", root.dbPath, sql]
    }

    Process {
        id: applyProc
        property string script: ""
        command: ["sh", "-c", script]
    }
}
