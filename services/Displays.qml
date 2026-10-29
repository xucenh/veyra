pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Display manager state. Compositor-agnostic facade: DB layer, the shared
// panel API (`draft`/`merge`/`saveAll`/…), and the compositor-free helpers.
// Reading connected monitors and applying a draft is delegated to a session
// backend reached through a STRING-url Loader:
//   services/session/DisplaysHyprland.qml (`hyprctl monitors all -j`,
//     `hyprctl eval hl.monitor({...})`)
//   services/session/DisplaysNiri.qml (`niri msg -j outputs`,
//     `niri msg output <name> mode/position/scale`)
// so only the running session's backend is ever compiled (same rule as
// Workspaces/Taskbar/Session).
//
// Persisted overrides live in quickshell.db (`displays` table, keyed by
// make|model|serial). The panel edits `draft`; Save writes DB + live-applies.
// Boot and hotplug auto-apply known rows — for niri this DB layer IS the
// persistence (its `niri msg output` overrides are temporary). Coordinates are
// layout px (negative allowed); panel center = 0,0 and the default monitor's
// center pixel sits at 0,0, i.e. its top-left is (-w/2,-h/2) of logical size.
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
    property bool _bootStarted: false

    // Session backend (null for a frame at startup, so every caller guards).
    readonly property var backend: backendLoader.item
    readonly property bool supported: root.backend ? !!root.backend.supported : false

    readonly property var scaleSteps: ["0.50", "0.75", "0.80", "1.00", "1.20", "1.25", "1.50", "1.75", "2.00"]

    function keyFor(m): string {
        return (m.make || "") + "|" + (m.model || "") + "|" + (m.serial || "");
    }

    function fmtHz(hz: real): string {
        return parseFloat(Number(hz).toFixed(2)).toString();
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

    // Accepts both shapes the backends produce: Hyprland's mode strings
    // ("1920x1080@144.00Hz") and niri's already-normalized mode objects.
    function parseModes(modes: var): var {
        const out = [];
        for (const m of modes || []) {
            if (m && typeof m === "object") {
                out.push({ w: Number(m.width), h: Number(m.height), hz: Number(m.refresh_rate) });
                continue;
            }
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

    // Live (normalized) entry for an output name, null when unknown.
    function liveByName(name: string): var {
        for (const l of root.live)
            if (String(l.name) === name)
                return l;
        return null;
    }

    // Does this draft entry differ from what the compositor is currently
    // running? A re-apply with identical values still makes the compositor
    // reconfigure the output (output events, modeset, popup surfaces moving
    // between screens), and every one of those is a chance to hit the Qt 6.12
    // `QPlatformScreen::screen()` null-deref crash. Refresh is compared with a
    // tolerance because a drafted value may be the rounded combo label
    // ("144") of the real mode (144.003).
    //
    // Position is only meaningful with more than one output: niri centers a
    // lone output and reports its own configured x/y (0,0), so a stored
    // centered row (-960,-540) looks like a change on EVERY boot and moved the
    // output ~1.4 s after login with the bar already mapped. That reconfig is
    // what armed the Qt 6.12 crash: the shell died 17 s later, the moment the
    // next surface (toast/panel) got its first wl_surface.enter and Qt walked
    // the stale screen list.
    function changed(e: var): bool {
        const l = root.liveByName(String(e.name || ""));
        if (!l)
            return true;
        const multi = root.live.length > 1;
        return Number(e.width) !== Number(l.width)
            || Number(e.height) !== Number(l.height)
            || Math.abs(Number(e.refresh) - Number(l.refresh)) > 0.49
            || Math.abs(Number(e.scale) - Number(l.scale)) > 0.001
            || (multi && (Math.round(e.x) !== Math.round(l.x) || Math.round(e.y) !== Math.round(l.y)));
    }

    // Plain draft entries -> backend commands. Entries already matching the
    // live state are dropped, so save/boot with no real change is a no-op (no
    // process fork, no output event).
    function applyEntries(entries: var): void {
        if (!root.backend)
            return;
        const todo = [];
        for (const e of entries)
            if (root.changed(e))
                todo.push(e);
        if (todo.length === 0)
            return;
        console.log("displays: applying " + todo.length + " change(s)");
        root.backend.apply(todo);
        root.noteApplied(todo);
    }

    // Record what we just asked the compositor for. Our own change makes the
    // compositor emit output events, which come back as `monitorsChanged` ->
    // refresh -> merge -> applyDbRows; without this the stored row would be
    // compared against the not-yet-re-read live state and re-applied every time
    // (measured: 5 applies per boot), churning outputs and reopening the Qt
    // screen-change crash window. A panel open re-reads the real state anyway.
    function noteApplied(entries: var): void {
        for (const e of entries) {
            const l = root.liveByName(String(e.name || ""));
            if (!l)
                continue;
            l.width = e.width;
            l.height = e.height;
            l.refresh = e.refresh;
            l.scale = e.scale;
            l.x = e.x;
            l.y = e.y;
        }
    }

    // Called by the backend when its monitor read finished.
    function setLive(arr: var): void {
        root.live = arr;
        root.merge(root._autoApply);
        root._autoApply = false;
        if (root._pendingRefresh) {
            root._pendingRefresh = false;
            root.refresh(false);
        }
    }

    // Boot/hotplug path: apply stored rows for connected monitors only.
    function applyDbRows(): void {
        const entries = [];
        for (const e of root.draft)
            if (root.db[e.key])
                entries.push(e);
        root.applyEntries(entries);
    }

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
                refresh: row ? row.refresh : m.refresh,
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
        if (!root.backend)
            return;
        if (root.backend.busy) {
            root._autoApply = root._autoApply || autoApply;
            root._pendingRefresh = true;
            return;
        }
        root._autoApply = autoApply;
        root.backend.read();
    }

    // Boot chain: schema -> load -> read (auto-applying stored rows on first
    // boot). Runs once the backend exists: the Loader is a sibling, so it must
    // not be touched from its own onLoaded (later ids do not exist yet).
    function boot(): void {
        if (root._bootStarted)
            return;
        if (!root.backend) {
            bootTimer.restart();
            return;
        }
        root._bootStarted = true;
        bootProc.running = true;
    }

    Component.onCompleted: Qt.callLater(root.boot)

    Timer {
        id: bootTimer
        interval: 200
        repeat: true
        running: false
        onTriggered: root.boot()
    }

    Loader {
        id: backendLoader
        // Relative to this file, so the two backends live in services/session/
        // and are never registered as module types.
        source: Session.isNiri ? "session/DisplaysNiri.qml" : "session/DisplaysHyprland.qml"
        onLoaded: item.displays = root
    }

    Connections {
        target: Session.ops
        // `added` = output added (true) vs removed (false): a known row is
        // auto-applyable on plug-in, never on unplug. Both session backends
        // emit this (Hyprland monitoradded/removed, niri output events).
        function onMonitorsChanged(added: bool): void {
            root.refresh(added);
        }
    }

    // Schema + stored rows in ONE sqlite3 fork (was two chained processes).
    // Both statements are idempotent; `-json` only emits the SELECT result.
    Process {
        id: bootProc
        running: false
        command: ["sqlite3", "-json", root.dbPath,
            "CREATE TABLE IF NOT EXISTS displays(key TEXT PRIMARY KEY,name TEXT,description TEXT,make TEXT,model TEXT,serial TEXT,width INTEGER,height INTEGER,refresh REAL,scale REAL,x INTEGER,y INTEGER,is_default INTEGER,updated_at INTEGER);"
            + "SELECT key,name,description,make,model,serial,width,height,refresh,scale,x,y,is_default FROM displays;"]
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
                root.refresh(root._autoApply);
            }
        }
    }

    Process {
        id: writeProc
        property string sql: ""
        command: ["sqlite3", root.dbPath, sql]
    }
}
