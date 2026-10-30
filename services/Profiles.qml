pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Appearance profiles, persisted in ~/.config/quickshell/quickshell.db (one
// table for the rows + one for the per-mode selection, plus a `profile_meta`
// row so a user who deletes every profile is not re-seeded on the next start).
//
// A profile belongs to ONE power mode and stores SPARSE overrides of the
// appearance keys below: a key that is present is applied, a key that is
// absent is inherited (left exactly as the desktop is). Applying a profile
// WRITES the values into Settings (and therefore into settings.json) — there
// is no second appearance truth and no capture/restore bookkeeping.
//
// Selection:
//   * a mode's selection is the DB profile_selection row; clicking a profile
//     in the power panel selects AND applies it.
//   * switching power MODE (PowerMode.set) applies the mode's FIRST profile
//     (position 0), which is the mode's canonical look.
//   * a mode with no profiles at all applies the built-in mode defaults
//     (below), never a reset of the rest of the desktop beyond those keys.
//   * the selected profile cannot be deleted.
//
// Power-saver is special ON PURPOSE: animations, shadows and niri blur cost
// GPU for nothing in that mode, so they are forced off for EVERY profile of
// power-saver, their editor rows are locked ("forced off") and the settings
// window's own rows for them go inert while the mode is active. Nothing else
// is locked (gaps, borders, radius and the bar cost no continuous GPU).
//
// The rows live in a QML model loaded at boot (measured: a row is 1-2 KB of
// JSON, a handful of profiles is a few KB) and are re-read from the DB after
// every write, so the DB stays the source of truth; no write path mutates only
// memory.
Singleton {
    id: root

    readonly property string dbPath: (Quickshell.env("HOME") || "")
        + "/.config/quickshell/quickshell.db"
    // Old one-word decoration selection; read once to seed + migrate, then
    // deleted (profiles own the look now).
    readonly property string decorPath: (Quickshell.env("XDG_CACHE_HOME")
        || (Quickshell.env("HOME") || "") + "/.cache") + "/power-decor"

    // Editable keys, in editor order. `group` picks the settings section,
    // `kind` the control; number limits mirror services/Settings.qml.
    readonly property var keys: [
        { key: "animations", label: "animations", kind: "bool", group: "effects" },
        { key: "shadows", label: "shadows", kind: "bool", group: "effects" },
        { key: "blur", label: "background blur", kind: "bool", group: "effects" },
        { key: "gaps", label: "window gaps", kind: "bool", group: "effects" },
        { key: "corners", label: "rounded corners", kind: "bool", group: "shape" },
        { key: "roundness", label: "corner roundness", kind: "number",
            group: "shape", from: 0, to: 1, step: 0.05, unit: "%" },
        { key: "borders", label: "borders", kind: "bool", group: "shape" },
        { key: "borderWidth", label: "border width", kind: "number",
            group: "shape", from: Settings.borderMin, to: Settings.borderMax,
            step: 1, unit: "px" },
        { key: "barBorderWidth", label: "bar border width", kind: "number",
            group: "shape", from: Settings.borderMin, to: Settings.borderMax,
            step: 1, unit: "px" },
        { key: "borderOpacity", label: "border opacity", kind: "bool", group: "shape" },
        { key: "barFloating", label: "floating bar", kind: "bool", group: "bar" },
        { key: "barHeight", label: "bar height", kind: "number", group: "bar",
            from: Settings.barMin, to: Settings.barMax, step: 1, unit: "px" },
        { key: "barSideMargin", label: "bar side inset", kind: "number",
            group: "bar", from: Settings.barMarginMin, to: Settings.barMarginMax,
            step: 1, unit: "px" }
    ]

    // ── model ────────────────────────────────────────────────────────────
    // `rows` holds NAMES ONLY (id/mode/name/position): the power panel opens
    // from this list, so it must never depend on the payload JSON. The sparse
    // overrides are fetched per profile into `payloads` (id -> values) the
    // moment one is selected or opened in the editor, and kept afterwards.
    property var rows: []
    property var payloads: ({})
    // mode -> profile id
    property var selection: ({})
    property bool loaded: false

    property var _dirty: []
    property var _queue: []
    property var _fetches: []
    property var _fetchCurrent: null
    property string _fetchText: ""
    property bool _fetching: false
    property bool _writing: false
    property bool _reloading: false
    property bool _reloadPending: false
    property bool _seeding: false
    property bool _seeded: false
    property bool _seedFailed: false
    property string _pendingMode: ""
    property string _decor: ""
    property bool _decorReady: false

    function sqlQuote(value) {
        const s = value === undefined || value === null ? "" : String(value);
        return "'" + s.replace(/'/g, "''") + "'";
    }

    // `values` is an SQL keyword: the JSON column MUST be called something else
    // or every CREATE/INSERT/SELECT fails with a parse error and the whole
    // schema silently disappears (the profile list then shows an optimistic
    // row for a few ms and drops it again).
    function schemaSql() {
        return "CREATE TABLE IF NOT EXISTS profiles ("
            + "id TEXT PRIMARY KEY,"
            + "mode TEXT NOT NULL DEFAULT '',"
            + "name TEXT NOT NULL DEFAULT '',"
            + "position INTEGER NOT NULL DEFAULT 0,"
            + "payload TEXT NOT NULL DEFAULT '{}',"
            + "updated_at INTEGER NOT NULL DEFAULT 0);"
            + "CREATE TABLE IF NOT EXISTS profile_selection ("
            + "mode TEXT PRIMARY KEY,"
            + "profile_id TEXT NOT NULL DEFAULT '');"
            + "CREATE TABLE IF NOT EXISTS profile_meta ("
            + "key TEXT PRIMARY KEY,"
            + "value TEXT NOT NULL DEFAULT '');";
    }

    // ONE row-emitting statement: `sqlite3 -json` prints one array PER
    // statement, so a second SELECT would break JSON.parse (see AGENTS.md).
    // Meta rows come along in the same result (kind 'm').
    // Names only: the payload JSON is NOT read here (see payloads).
    function loadSql() {
        return root.schemaSql()
            + "SELECT 'p' AS kind, id, mode, name, position, '' AS payload, '' AS profile_id FROM profiles "
            + "UNION ALL SELECT 's' AS kind, '', mode, '', 0, '', profile_id FROM profile_selection "
            + "UNION ALL SELECT 'm' AS kind, '', '', key, 0, value, '' FROM profile_meta;";
    }

    function ensureLoaded() {
        if (!root.loaded)
            root.reload();
    }

    function reload() {
        if (root._reloading) {
            root._reloadPending = true;
            return;
        }
        root._reloading = true;
        loadProc.command = ["sqlite3", "-cmd", ".timeout 3000", "-json",
            root.dbPath, root.loadSql()];
        loadProc.running = true;
    }

    function gotRows(text) {
        const t = String(text).trim();
        let data = [];
        if (t !== "") {
            try {
                data = JSON.parse(t);
            } catch (e) {
                console.warn("Profiles: unreadable DB rows: " + e);
                return;
            }
        }
        const rows = [];
        const selection = {};
        let seeded = false;
        for (const r of data) {
            if (r.kind === "s") {
                selection[r.mode] = r.profile_id === undefined ? "" : r.profile_id;
            } else if (r.kind === "m") {
                if (r.name === "seeded" && r.payload === "1")
                    seeded = true;
            } else {
                rows.push({
                    id: String(r.id || ""),
                    mode: String(r.mode || ""),
                    name: String(r.name || ""),
                    position: r.position | 0
                });
            }
        }
        rows.sort((a, b) => a.mode === b.mode
            ? a.position - b.position : a.mode < b.mode ? -1 : 1);
        // Keep the cached payloads of rows that still exist; nothing else is
        // ever dropped by a reload (a cached payload is refreshed by our own
        // writes and by nothing else).
        const cache = {};
        for (const p of rows)
            if (root.payloads[p.id] !== undefined)
                cache[p.id] = root.payloads[p.id];
        root.rows = rows;
        root.payloads = cache;
        root.selection = selection;
        root._seeded = seeded;
        root.loaded = true;
        if (rows.length === 0 && !seeded) {
            root.seed();
        } else if (root._pendingMode !== "") {
            const mode = root._pendingMode;
            root._pendingMode = "";
            root.activateMode(mode);
        }
    }

    // ── rows / lookup ────────────────────────────────────────────────────
    function rowsFor(mode) {
        return root.rows.filter(r => r.mode === mode);
    }

    function byId(id) {
        for (const r of root.rows)
            if (r.id === id)
                return r;
        return null;
    }

    // Selected for its own mode (drives the panel highlight and the
    // cannot-delete rule, independent of which mode is running right now).
    function isActive(id) {
        const p = root.byId(id);
        return !!p && root.selection[p.mode] === id;
    }

    // Selected AND its mode is the running one: only then may an edit apply
    // live. Editing another mode's selected profile must stay a DB edit.
    function isLive(id) {
        const p = root.byId(id);
        return !!p && PowerMode.mode === p.mode && root.selection[p.mode] === id;
    }

    function activeFor(mode) {
        const list = root.rowsFor(mode);
        const sel = root.selection[mode] || "";
        for (const r of list)
            if (r.id === sel)
                return r;
        return list.length > 0 ? list[0] : null;
    }

    function isLocked(key, mode) {
        return mode === "power-saver"
            && (key === "animations" || key === "shadows" || key === "blur");
    }

    // ── payload cache (lazy, one fork per profile) ───────────────────────
    function hasValues(id) { return root.payloads[id] !== undefined; }

    function valuesOf(id) {
        const v = root.payloads[id];
        return v && typeof v === "object" ? v : {};
    }

    // Read one profile's overrides from the DB. `apply` = also write them into
    // Settings (selection); otherwise it just fills the editor.
    function ensureValues(id, apply) {
        if (id === "" || root.hasValues(id) || !root.byId(id))
            return;
        if (!root._fetches.some(f => f.id === id))
            root._fetches = root._fetches.concat([{ id: id, apply: !!apply }]);
        root.pumpFetch();
    }

    function pumpFetch() {
        if (root._fetching || root._fetches.length === 0)
            return;
        root._fetching = true;
        root._fetchCurrent = root._fetches[0];
        root._fetches = root._fetches.slice(1);
        root._fetchText = "";
        fetchProc.command = ["sqlite3", "-cmd", ".timeout 3000", "-json",
            root.dbPath, "SELECT payload FROM profiles WHERE id="
            + root.sqlQuote(root._fetchCurrent.id) + ";"];
        fetchProc.running = true;
    }

    function gotPayload() {
        const f = root._fetchCurrent;
        root._fetchCurrent = null;
        root._fetching = false;
        if (f) {
            let values = {};
            try {
                const data = JSON.parse(String(root._fetchText).trim() || "[]");
                const raw = data.length > 0 ? data[0].payload : "{}";
                values = JSON.parse(raw || "{}");
            } catch (e) {
                values = {};
            }
            if (!values || typeof values !== "object")
                values = {};
            const next = Object.assign({}, root.payloads);
            next[f.id] = values;
            root.payloads = next;
            const p = root.byId(f.id);
            if (f.apply && p)
                root.applyValues(values, p.mode);
        }
        root.pumpFetch();
    }

    // ── defaults (a mode with no profile) ────────────────────────────────
    // Every profile-editable key at its built-in value; power-saver's effects
    // rule is applied by applyValues().
    function defaults() {
        return {
            animations: true,
            shadows: true,
            blur: true,
            gaps: false,
            corners: true,
            roundness: Settings.roundnessMax,
            borders: true,
            borderWidth: 1,
            barBorderWidth: 1,
            borderOpacity: true,
            barFloating: true,
            barHeight: Settings.barDefault,
            barSideMargin: Settings.barMarginDefault,
            barLayout: {
                left: ["workspaces", "media"],
                center: ["taskbar"],
                right: ["tray", "keyboard", "notifications", "bluetooth",
                    "network", "battery", "clock"]
            }
        };
    }

    function currentValue(key) {
        switch (key) {
        case "animations": return Settings.animationsEnabled;
        case "shadows": return Settings.shadowsEnabled;
        case "blur": return Settings.niriBlur;
        case "gaps": return Settings.niriGaps;
        case "corners": return Settings.cornersEnabled;
        case "roundness": return Settings.roundness;
        case "borders": return Settings.bordersEnabled;
        case "borderWidth": return Settings.borderWidth;
        case "barBorderWidth": return Settings.barBorderWidth;
        case "borderOpacity": return Settings.borderOpacity;
        case "barFloating": return Settings.barFloating;
        case "barHeight": return Settings.barHeight;
        case "barSideMargin": return Settings.barSideMargin;
        case "barLayout":
            return { left: Settings.barLeft.slice(),
                center: Settings.barCenter.slice(),
                right: Settings.barRight.slice() };
        }
        return undefined;
    }

    function capture() {
        const out = {};
        for (const k of root.keys)
            out[k.key] = root.currentValue(k.key);
        out.barLayout = root.currentValue("barLayout");
        return out;
    }

    function layoutOf(id) {
        const stored = root.hasValues(id) ? root.valuesOf(id).barLayout : undefined;
        const base = stored || root.currentValue("barLayout");
        return {
            left: Array.isArray(base.left) ? base.left.slice() : [],
            center: Array.isArray(base.center) ? base.center.slice() : [],
            right: Array.isArray(base.right) ? base.right.slice() : []
        };
    }

    // ── apply ────────────────────────────────────────────────────────────
    function applyLayout(layout) {
        if (!layout)
            return;
        // Same sanitize as a hand-edited settings.json (unknown ids dropped,
        // no duplicates): the stored profile layout can be stale after a
        // widget was removed from the registry.
        Settings.applyBarLayout({ barLeft: layout.left,
            barCenter: layout.center, barRight: layout.right });
    }

    function applyValues(values, mode) {
        if (!values)
            return;
        if (typeof values.animations === "boolean")
            Settings.setAnimationsEnabled(values.animations);
        if (typeof values.shadows === "boolean")
            Settings.setShadowsEnabled(values.shadows);
        if (typeof values.blur === "boolean")
            Settings.niriBlur = values.blur;
        if (typeof values.gaps === "boolean")
            Settings.niriGaps = values.gaps;
        if (typeof values.corners === "boolean")
            Settings.cornersEnabled = values.corners;
        if (typeof values.roundness === "number")
            Settings.setRoundness(values.roundness);
        if (typeof values.borders === "boolean")
            Settings.bordersEnabled = values.borders;
        if (typeof values.borderWidth === "number")
            Settings.setBorderWidth(values.borderWidth);
        if (typeof values.barBorderWidth === "number")
            Settings.setBarBorderWidth(values.barBorderWidth);
        if (typeof values.borderOpacity === "boolean")
            Settings.borderOpacity = values.borderOpacity;
        if (typeof values.barFloating === "boolean")
            Settings.setBarFloating(values.barFloating);
        if (typeof values.barHeight === "number")
            Settings.setBarHeight(values.barHeight);
        if (typeof values.barSideMargin === "number")
            Settings.setBarSideMargin(values.barSideMargin);
        if (values.barLayout)
            root.applyLayout(values.barLayout);
        // Power-saver: forced off whatever the profile says.
        if (mode === "power-saver") {
            Settings.setAnimationsEnabled(false);
            Settings.setShadowsEnabled(false);
            Settings.niriBlur = false;
        }
        Settings.schedulePersist();
    }

    function applyModeDefaults(mode) {
        root.applyValues(root.defaults(), mode);
    }

    // Mode invariant, NOT a profile apply: booting into power-saver must leave
    // settings.json alone (boot = restore only, no DB re-apply) but the saver's
    // effects rule still holds, so only the three locked keys are forced.
    function applySaverLock() {
        if (!Settings.animationsEnabled && !Settings.shadowsEnabled
                && !Settings.niriBlur)
            return;
        Settings.setAnimationsEnabled(false);
        Settings.setShadowsEnabled(false);
        Settings.niriBlur = false;
        Settings.schedulePersist();
    }

    // Mode switch: the mode's FIRST profile is its canonical look. Before the
    // rows are loaded the mode is remembered and applied after the read, so a
    // fast mode switch can never fall through to the defaults.
    function activateMode(mode) {
        if (!root.loaded) {
            root._pendingMode = mode;
            root.ensureLoaded();
            return;
        }
        const list = root.rowsFor(mode);
        if (list.length === 0) {
            root.applyModeDefaults(mode);
            return;
        }
        root.select(list[0].id);
    }

    // Explicit selection (power panel / editor click): applies live. The
    // payload is fetched on demand (names-only list), so the click may resolve
    // one sqlite fork later instead of blocking the panel.
    function select(id) {
        const p = root.byId(id);
        if (!p)
            return;
        const sel = Object.assign({}, root.selection);
        sel[p.mode] = p.id;
        root.selection = sel;
        root.queue("INSERT INTO profile_selection (mode,profile_id) VALUES ("
            + root.sqlQuote(p.mode) + "," + root.sqlQuote(p.id)
            + ") ON CONFLICT(mode) DO UPDATE SET profile_id=excluded.profile_id;");
        if (root.hasValues(id)) {
            root.applyValues(root.valuesOf(id), p.mode);
            return;
        }
        root.ensureValues(id, true);
    }

    // ── mutations ────────────────────────────────────────────────────────
    function add(mode) {
        const list = root.rowsFor(mode);
        const id = "p" + Date.now().toString(36)
            + Math.random().toString(36).slice(2, 6);
        const p = {
            id: id,
            mode: mode,
            name: "profile " + (list.length + 1),
            position: list.length
        };
        const values = root.capture();
        root.rows = root.rows.concat([p]);
        // New profiles start as a capture of the current desktop (every key
        // overridden); the user drops keys back to inherit. The capture is
        // already in memory, so no fetch is ever needed for it.
        const payloads = Object.assign({}, root.payloads);
        payloads[id] = values;
        root.payloads = payloads;
        root.queue(root.upsertSql(p));
        return id;
    }

    function remove(id) {
        const p = root.byId(id);
        // The selected profile is never deletable (the panel would highlight a
        // row that is gone and the desktop would silently keep its values).
        if (!p || root.isActive(id))
            return;
        root.rows = root.rows.filter(r => r.id !== id);
        root._dirty = root._dirty.filter(x => x !== id);
        root._fetches = root._fetches.filter(f => f.id !== id);
        const payloads = Object.assign({}, root.payloads);
        delete payloads[id];
        root.payloads = payloads;
        root.queue("DELETE FROM profiles WHERE id=" + root.sqlQuote(id) + ";");
    }

    function rename(id, name) {
        const p = root.byId(id);
        const t = String(name === undefined || name === null ? "" : name);
        if (!p || p.name === t)
            return;
        root.rows = root.rows.map(r => r.id === id
            ? Object.assign({}, r, { name: t }) : r);
        root.markDirty(id);
    }

    function setValue(id, key, value) {
        const p = root.byId(id);
        if (!p || root.isLocked(key, p.mode))
            return;
        // Never build an override from a half-loaded payload: ask for the
        // stored one first, the next click lands.
        if (!root.hasValues(id)) {
            root.ensureValues(id, false);
            return;
        }
        const values = Object.assign({}, root.valuesOf(id));
        values[key] = value;
        root.updateValues(id, values);
    }

    function clearValue(id, key) {
        const p = root.byId(id);
        if (!p)
            return;
        if (!root.hasValues(id)) {
            root.ensureValues(id, false);
            return;
        }
        const values = Object.assign({}, root.valuesOf(id));
        delete values[key];
        root.updateValues(id, values);
    }

    function captureInto(id) {
        if (root.byId(id))
            root.updateValues(id, root.capture());
    }

    function clearAll(id) {
        if (root.byId(id))
            root.updateValues(id, {});
    }

    function updateValues(id, values) {
        const p = root.byId(id);
        if (!p)
            return;
        const payloads = Object.assign({}, root.payloads);
        payloads[id] = values;
        root.payloads = payloads;
        root.markDirty(id);
        // Live preview only for the ACTIVE profile of the RUNNING mode;
        // editing any other row is a pure DB edit.
        if (root.isLive(id))
            root.applyValues(values, p.mode);
    }

    function moveWidget(id, kind, zone, index) {
        const p = root.byId(id);
        if (!p || !BarWidgets.isKnown(kind))
            return;
        const layout = root.layoutOf(id);
        layout.left = layout.left.filter(x => x !== kind);
        layout.center = layout.center.filter(x => x !== kind);
        layout.right = layout.right.filter(x => x !== kind);
        const target = zone === "left" ? layout.left
            : zone === "center" ? layout.center
            : zone === "right" ? layout.right : null;
        if (target) {
            const i = (index === undefined || index < 0 || index > target.length)
                ? target.length : index;
            target.splice(i, 0, kind);
        }
        root.setValue(id, "barLayout", layout);
    }

    // ── DB writes (debounced, serialized) ────────────────────────────────
    function upsertSql(p) {
        const head = "INSERT INTO profiles (id,mode,name,position,payload,updated_at) VALUES (";
        const tail = ") ON CONFLICT(id) DO UPDATE SET name=excluded.name,"
            + "position=excluded.position,payload=excluded.payload,"
            + "updated_at=excluded.updated_at;";
        if (!root.hasValues(p.id)) {
            // Rename-only write for a payload that was never fetched (the panel
            // never loads one): DO NOT write the empty cache back over it.
            return head
                + [root.sqlQuote(p.id), root.sqlQuote(p.mode),
                    root.sqlQuote(p.name), p.position | 0, "'{}'",
                    Date.now()].join(",")
                + ") ON CONFLICT(id) DO UPDATE SET name=excluded.name,"
                + "position=excluded.position,"
                + "updated_at=excluded.updated_at;";
        }
        return head
            + [root.sqlQuote(p.id), root.sqlQuote(p.mode), root.sqlQuote(p.name),
                p.position | 0, root.sqlQuote(JSON.stringify(root.valuesOf(p.id))),
                Date.now()].join(",")
            + tail;
    }

    function markDirty(id) {
        if (root._dirty.indexOf(id) < 0)
            root._dirty = root._dirty.concat([id]);
        flushTimer.restart();
    }

    function flush() {
        if (root._dirty.length === 0)
            return;
        const ids = root._dirty;
        root._dirty = [];
        for (const id of ids) {
            const p = root.byId(id);
            if (p)
                root.queue(root.upsertSql(p));
        }
    }

    function queue(sql) {
        root._queue = root._queue.concat([sql]);
        root.pump();
    }

    function pump() {
        if (root._writing)
            return;
        // Unsaved row edits go in BEFORE the reload, never after: a reload
        // that ran while `_dirty` still held them would replace the in-memory
        // rows with the older DB copy and the debounced flush would then write
        // that older copy back.
        if (root._queue.length === 0 && root._dirty.length > 0) {
            root.flush();
            return;
        }
        if (root._queue.length === 0) {
            root.reload();
            return;
        }
        root._writing = true;
        writeProc.command = ["sqlite3", "-cmd", ".timeout 3000", root.dbPath,
            root._queue[0]];
        writeProc.running = true;
    }

    Timer {
        id: flushTimer
        interval: 250
        repeat: false
        onTriggered: root.flush()
    }

    Process {
        id: writeProc
        running: false
        onExited: {
            root._writing = false;
            root._queue = root._queue.slice(1);
            root.pump();
        }
    }

    Process {
        id: loadProc
        running: false
        command: ["true"]
        stdout: StdioCollector {
            onStreamFinished: root.gotRows(this.text)
        }
        onExited: {
            root._reloading = false;
            if (root._reloadPending) {
                root._reloadPending = false;
                root.reload();
            }
        }
    }

    // One profile's payload, only when it is needed (selection / editor).
    Process {
        id: fetchProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: root._fetchText = this.text
        }
        onExited: root.gotPayload()
    }

    // ── first-run seeding + migration of the old decor word ──────────────
    function presetValues(mode, square) {
        const v = root.defaults();
        v.gaps = !square;
        v.corners = !square;
        v.barFloating = !square;
        // The old profiles: "lite" (saver, ultra performance) zeroed shadows,
        // animations and the border opacity; the saver additionally locked blur.
        if (mode === "power-saver" || (mode === "performance" && square)) {
            v.animations = false;
            v.shadows = false;
            v.borderOpacity = false;
        }
        if (mode === "power-saver")
            v.blur = false;
        return v;
    }

    function seedSql() {
        const decor = root._decor === "square" ? "square" : "rounded";
        const names = {
            "power-saver": ["ultra power saver", "moderate"],
            "balanced": ["productivity", "normal"],
            "performance": ["ultra performance", "smooth"]
        };
        const parts = [];
        for (const mode of ["power-saver", "balanced", "performance"]) {
            const order = decor === "square" ? [true, false] : [false, true];
            for (let i = 0; i < order.length; i++) {
                const square = order[i];
                const id = "seed-" + mode + "-" + (square ? "square" : "rounded");
                parts.push("INSERT OR REPLACE INTO profiles "
                    + "(id,mode,name,position,payload,updated_at) VALUES ("
                    + [root.sqlQuote(id), root.sqlQuote(mode),
                        root.sqlQuote(names[mode][square ? 0 : 1]), i,
                        root.sqlQuote(JSON.stringify(root.presetValues(mode, square))),
                        Date.now()].join(",") + ");");
            }
            // The migrated old choice is both first (mode switch) and selected.
            parts.push("INSERT OR REPLACE INTO profile_selection (mode,profile_id) VALUES ("
                + root.sqlQuote(mode) + ","
                + root.sqlQuote("seed-" + mode + "-" + decor) + ");");
        }
        parts.push("INSERT OR REPLACE INTO profile_meta (key,value) VALUES ('seeded','1');");
        return parts.join("");
    }

    function seed() {
        // `_seedFailed` stops a read-only/failed DB from re-forking sqlite3 on
        // every reload: one attempt per shell run is enough.
        if (root._seeding || root._seeded || root._seedFailed
                || !root._decorReady)
            return;
        root._seeding = true;
        seedProc.command = ["sqlite3", "-cmd", ".timeout 3000", root.dbPath,
            root.seedSql()];
        seedProc.running = true;
    }

    Process {
        id: seedProc
        running: false
        onExited: {
            root._seeding = false;
            root._seedFailed = root.exitCode !== 0;
            root._seeded = true;
            // The decoration word is dead: profiles own the look now.
            rmProc.running = true;
            root.reload();
        }
    }

    Process {
        id: rmProc
        running: false
        command: ["rm", "-f", root.decorPath]
    }

    FileView {
        id: decorView
        path: root.decorPath
        onLoaded: root.gotDecor(this.text())
        onLoadFailed: root.gotDecor("")
    }

    function gotDecor(text) {
        if (root._decorReady)
            return;
        root._decor = String(text).trim();
        root._decorReady = true;
        if (root.loaded && root.rows.length === 0)
            root.seed();
    }

    Connections {
        target: Startup

        function onWarmChanged() {
            if (Startup.warm)
                root.ensureLoaded();
        }
    }
}
