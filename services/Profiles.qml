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
// Power-saver is special ON PURPOSE: shadows, transparency and blur cost GPU
// for nothing in that mode, so they are forced off for EVERY profile of
// power-saver, their editor rows are locked ("forced off") and the settings
// window's own rows for them go inert while the mode is active. Animations are
// NOT forced: they stay a normal profile key, so a saver profile may keep them
// on (the seeded saver presets still default them off). Nothing else is locked
// (gaps, borders, radius and the bar cost no continuous GPU).
//
// The rows live in a QML model loaded at boot (measured: a row is 1-2 KB of
// JSON, a handful of profiles is a few KB) and are re-read from the DB after
// every write, so the DB stays the source of truth; no write path mutates only
// memory.
Singleton {
    id: root

    // Old one-word decoration selection; read once to seed + migrate, then
    // deleted (profiles own the look now).
    readonly property string decorPath: (Quickshell.env("XDG_CACHE_HOME")
        || (Quickshell.env("HOME") || "") + "/.cache") + "/power-decor"

    // Editable keys, in editor order. `group` picks the settings section,
    // `kind` the control; number limits mirror services/Settings.qml. `only`
    // hides a compositor-specific row on the other session; `decimals` drives
    // the slider value text (unit "%" is shown as a percentage).
    readonly property var keys: [
        { key: "animations", label: "animations", kind: "bool", group: "effects" },
        { key: "shadows", label: "shadows", kind: "bool", group: "effects" },
        { key: "shadowSoftness", label: "shadow softness", kind: "number",
            group: "effects", from: Settings.shadowSoftnessMin,
            to: Settings.shadowSoftnessMax, step: 1, unit: "px" },
        { key: "shadowSpread", label: "shadow spread", kind: "number",
            group: "effects", from: Settings.shadowSpreadMin,
            to: Settings.shadowSpreadMax, step: 1, unit: "px" },
        { key: "shadowOffsetX", label: "shadow offset x", kind: "number",
            group: "effects", from: Settings.shadowOffsetMin,
            to: Settings.shadowOffsetMax, step: 1, unit: "px" },
        { key: "shadowOffsetY", label: "shadow offset y", kind: "number",
            group: "effects", from: Settings.shadowOffsetMin,
            to: Settings.shadowOffsetMax, step: 1, unit: "px" },
        { key: "hyprShadowRenderPower", label: "shadow falloff power",
            kind: "number", group: "effects", only: "hypr",
            from: Settings.hyprShadowRenderPowerMin,
            to: Settings.hyprShadowRenderPowerMax, step: 1 },
        { key: "hyprShadowScale", label: "shadow scale", kind: "number",
            group: "effects", only: "hypr", from: Settings.hyprShadowScaleMin,
            to: Settings.hyprShadowScaleMax, step: 0.05, unit: "x",
            decimals: 2 },
        { key: "hyprShadowSharp", label: "sharp shadow edges", kind: "bool",
            group: "effects", only: "hypr" },
        { key: "niriShadowBehindWindow", label: "shadow behind window",
            kind: "bool", group: "effects", only: "niri" },
        { key: "transparency", label: "transparency", kind: "bool", group: "effects" },
        { key: "transparencyLevel", label: "transparency level", kind: "number",
            group: "effects", from: Settings.transparencyMin,
            to: Settings.transparencyMax, step: 0.05, unit: "%" },
        { key: "transparencyInner", label: "transparent inner surfaces",
            kind: "bool", group: "effects" },
        { key: "blur", label: "background blur", kind: "bool", group: "effects" },
        { key: "blurPasses", label: "blur passes", kind: "number",
            group: "effects", from: Settings.blurPassesMin,
            to: Settings.blurPassesMax, step: 1 },
        { key: "blurNoise", label: "blur noise", kind: "number",
            group: "effects", from: Settings.blurNoiseMin,
            to: Settings.blurNoiseMax, step: 0.005, decimals: 3 },
        { key: "blurSaturation", label: "blur saturation", kind: "number",
            group: "effects", from: Settings.blurSaturationMin,
            to: Settings.blurSaturationMax, step: 0.05, unit: "%" },
        { key: "niriBlurOffset", label: "blur offset", kind: "number",
            group: "effects", only: "niri", from: Settings.niriBlurOffsetMin,
            to: Settings.niriBlurOffsetMax, step: 0.1, decimals: 1 },
        { key: "hyprBlurSize", label: "blur size", kind: "number",
            group: "effects", only: "hypr", from: Settings.hyprBlurSizeMin,
            to: Settings.hyprBlurSizeMax, step: 1, unit: "px" },
        { key: "hyprBlurContrast", label: "blur contrast", kind: "number",
            group: "effects", only: "hypr", from: Settings.hyprBlurContrastMin,
            to: Settings.hyprBlurContrastMax, step: 0.05, decimals: 2 },
        { key: "hyprBlurBrightness", label: "blur brightness", kind: "number",
            group: "effects", only: "hypr", from: Settings.hyprBlurBrightnessMin,
            to: Settings.hyprBlurBrightnessMax, step: 0.05, decimals: 2 },
        { key: "gaps", label: "window gaps", kind: "bool", group: "effects" },
        { key: "fontScale", label: "font size", kind: "number", group: "text",
            from: Settings.scaleMin, to: Settings.scaleMax, step: 0.05,
            unit: "%" },
        { key: "fontRegular", label: "interface font", kind: "text",
            group: "text", placeholder: "Iosevka" },
        { key: "fontFixed", label: "fixed-width font", kind: "text",
            group: "text", placeholder: "Iosevka Fixed" },
        { key: "fontIcons", label: "icon font", kind: "text", group: "text",
            placeholder: "IosevkaTerm Nerd Font" },
        { key: "iconScale", label: "icon size", kind: "number", group: "icons",
            from: Settings.scaleMin, to: Settings.scaleMax, step: 0.05,
            unit: "%" },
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

    // Power-saver forces transparency off. Remember the live value the first
    // time that lock engages, so leaving the mode can put it back for profiles
    // that do not override the key (absent = inherit, and the inherited value
    // would otherwise be the forced false). Cleared as soon as a non-saver
    // profile is applied.
    property var _saverTransparency: undefined

    property bool _seeding: false
    property bool _seeded: false
    property string _pendingMode: ""
    property string _decor: ""
    property bool _decorReady: false

    function ensureLoaded() {
        if (!root.loaded)
            root.reload();
    }

    function reload() {
        Store.call("profiles.load", {}, d => root.gotRows(d));
    }

    // A debounced write answers `queued`; the truth arrives as this push, so a
    // write never needs a re-read. Registered once (singleton lifetime).
    Component.onCompleted: Store.on("profiles", d => root.gotRows(d))

    function gotRows(data) {
        const rows = [];
        for (const r of data.rows || []) {
            rows.push({
                id: String(r.id || ""),
                mode: String(r.mode || ""),
                name: String(r.name || ""),
                position: r.position | 0
            });
        }
        const selection = {};
        for (const mode in data.selection || {})
            selection[mode] = String(data.selection[mode] || "");
        const seeded = data.seeded === true;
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
            && (key === "shadows" || key === "blur" || key === "transparency");
    }

    // Compositor-specific rows (shadow/blur tuning) only exist for the session
    // that has them, mirroring the settings window.
    function keyVisible(entry) {
        if (!entry || !entry.only)
            return true;
        return entry.only === "niri" ? Session.isNiri : !Session.isNiri;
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
        Store.call("profiles.payload", { id: id },
            d => root.gotPayload(id, apply, d));
    }

    function gotPayload(id, apply, d) {
        const values = d.payload && typeof d.payload === "object" ? d.payload : {};
        const next = Object.assign({}, root.payloads);
        next[id] = values;
        root.payloads = next;
        const p = root.byId(id);
        if (apply && p)
            root.applyValues(values, p.mode);
    }

    // ── defaults (a mode with no profile) ────────────────────────────────
    // Every profile-editable key at its built-in value; power-saver's effects
    // rule is applied by applyValues().
    function defaults() {
        return {
            animations: true,
            shadows: true,
            shadowSoftness: 14,
            shadowSpread: 2,
            shadowOffsetX: 0,
            shadowOffsetY: 0,
            hyprShadowRenderPower: 3,
            hyprShadowScale: 1.0,
            hyprShadowSharp: false,
            niriShadowBehindWindow: true,
            blur: true,
            blurPasses: 5,
            blurNoise: 0.0,
            blurSaturation: 1.0,
            niriBlurOffset: 0.0,
            hyprBlurSize: 4,
            hyprBlurContrast: 0.8916,
            hyprBlurBrightness: 1.0,
            transparency: true,
            transparencyLevel: 0.25,
            transparencyInner: false,
            gaps: false,
            fontScale: 1.0,
            fontRegular: "Iosevka",
            fontFixed: "Iosevka Fixed",
            fontIcons: "IosevkaTerm Nerd Font",
            iconScale: 1.0,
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
        case "shadowSoftness": return Settings.shadowSoftness;
        case "shadowSpread": return Settings.shadowSpread;
        case "shadowOffsetX": return Settings.shadowOffsetX;
        case "shadowOffsetY": return Settings.shadowOffsetY;
        case "hyprShadowRenderPower": return Settings.hyprShadowRenderPower;
        case "hyprShadowScale": return Settings.hyprShadowScale;
        case "hyprShadowSharp": return Settings.hyprShadowSharp;
        case "niriShadowBehindWindow": return Settings.niriShadowBehindWindow;
        case "blur": return Settings.blurEnabled;
        case "blurPasses": return Settings.blurPasses;
        case "blurNoise": return Settings.blurNoise;
        case "blurSaturation": return Settings.blurSaturation;
        case "niriBlurOffset": return Settings.niriBlurOffset;
        case "hyprBlurSize": return Settings.hyprBlurSize;
        case "hyprBlurContrast": return Settings.hyprBlurContrast;
        case "hyprBlurBrightness": return Settings.hyprBlurBrightness;
        case "transparency": return Settings.transparencyEnabled;
        case "transparencyLevel": return Settings.transparency;
        case "transparencyInner": return Settings.transparencyInner;
        case "gaps": return Settings.niriGaps;
        case "fontScale": return Settings.fontScale;
        case "fontRegular": return Settings.fontRegular;
        case "fontFixed": return Settings.fontFixed;
        case "fontIcons": return Settings.fontIcons;
        case "iconScale": return Settings.iconScale;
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
        if (typeof values.shadowSoftness === "number")
            Settings.setShadowSoftness(values.shadowSoftness);
        if (typeof values.shadowSpread === "number")
            Settings.setShadowSpread(values.shadowSpread);
        if (typeof values.shadowOffsetX === "number")
            Settings.setShadowOffsetX(values.shadowOffsetX);
        if (typeof values.shadowOffsetY === "number")
            Settings.setShadowOffsetY(values.shadowOffsetY);
        if (typeof values.hyprShadowRenderPower === "number")
            Settings.setHyprShadowRenderPower(values.hyprShadowRenderPower);
        if (typeof values.hyprShadowScale === "number")
            Settings.setHyprShadowScale(values.hyprShadowScale);
        if (typeof values.hyprShadowSharp === "boolean")
            Settings.setHyprShadowSharp(values.hyprShadowSharp);
        if (typeof values.niriShadowBehindWindow === "boolean")
            Settings.setNiriShadowBehindWindow(values.niriShadowBehindWindow);
        if (typeof values.blur === "boolean")
            Settings.setBlurEnabled(values.blur);
        if (typeof values.blurPasses === "number")
            Settings.setBlurPasses(values.blurPasses);
        if (typeof values.blurNoise === "number")
            Settings.setBlurNoise(values.blurNoise);
        if (typeof values.blurSaturation === "number")
            Settings.setBlurSaturation(values.blurSaturation);
        if (typeof values.niriBlurOffset === "number")
            Settings.setNiriBlurOffset(values.niriBlurOffset);
        if (typeof values.hyprBlurSize === "number")
            Settings.setHyprBlurSize(values.hyprBlurSize);
        if (typeof values.hyprBlurContrast === "number")
            Settings.setHyprBlurContrast(values.hyprBlurContrast);
        if (typeof values.hyprBlurBrightness === "number")
            Settings.setHyprBlurBrightness(values.hyprBlurBrightness);
        if (typeof values.transparency === "boolean")
            Settings.setTransparencyEnabled(values.transparency);
        if (typeof values.transparencyLevel === "number")
            Settings.setTransparency(values.transparencyLevel);
        if (typeof values.transparencyInner === "boolean")
            Settings.setTransparencyInner(values.transparencyInner);
        if (typeof values.gaps === "boolean")
            Settings.niriGaps = values.gaps;
        if (typeof values.fontScale === "number")
            Settings.setFontScale(values.fontScale);
        if (typeof values.fontRegular === "string")
            Settings.setFontRegular(values.fontRegular);
        if (typeof values.fontFixed === "string")
            Settings.setFontFixed(values.fontFixed);
        if (typeof values.fontIcons === "string")
            Settings.setFontIcons(values.fontIcons);
        if (typeof values.iconScale === "number")
            Settings.setIconScale(values.iconScale);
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
        // Power-saver: the GPU-heavy effects are forced off whatever the
        // profile says. Animations are a normal key above, so a saver profile
        // can keep them on.
        if (mode === "power-saver") {
            if (root._saverTransparency === undefined)
                root._saverTransparency = Settings.transparencyEnabled;
            Settings.setShadowsEnabled(false);
            Settings.setBlurEnabled(false);
            Settings.setTransparencyEnabled(false);
        } else if (root._saverTransparency !== undefined) {
            // A profile that names the key owns it (already applied above);
            // an inherited one gets the pre-saver value back.
            if (values.transparency === undefined)
                Settings.setTransparencyEnabled(root._saverTransparency);
            root._saverTransparency = undefined;
        }
        Settings.schedulePersist();
    }

    function applyModeDefaults(mode) {
        root.applyValues(root.defaults(), mode);
    }

    // Mode invariant, NOT a profile apply: booting into power-saver must leave
    // settings.json alone (boot = restore only, no DB re-apply) but the saver's
    // effects rule still holds, so only the three locked keys are forced.
    // Animations are deliberately untouched: they are a normal profile value.
    function applySaverLock() {
        if (!Settings.shadowsEnabled && !Settings.blurEnabled
                && !Settings.transparencyEnabled)
            return;
        if (root._saverTransparency === undefined)
            root._saverTransparency = Settings.transparencyEnabled;
        Settings.setShadowsEnabled(false);
        Settings.setBlurEnabled(false);
        Settings.setTransparencyEnabled(false);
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
        Store.call("profiles.select", { mode: p.mode, id: p.id });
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
        Store.call("profiles.put", root.putArgs(p));
        return id;
    }

    function remove(id) {
        const p = root.byId(id);
        // The selected profile is never deletable (the panel would highlight a
        // row that is gone and the desktop would silently keep its values).
        if (!p || root.isActive(id))
            return;
        root.rows = root.rows.filter(r => r.id !== id);
        const payloads = Object.assign({}, root.payloads);
        delete payloads[id];
        root.payloads = payloads;
        Store.call("profiles.delete", { id: id }, d => root.gotRows(d));
    }

    function rename(id, name) {
        const p = root.byId(id);
        const t = String(name === undefined || name === null ? "" : name);
        if (!p || p.name === t)
            return;
        root.rows = root.rows.map(r => r.id === id
            ? Object.assign({}, r, { name: t }) : r);
        root.persist(id);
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
        root.persist(id);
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

    // ── DB writes ────────────────────────────────────────────────────────
    // No queue, no timer: the store's writer thread coalesces repeated writes of
    // the same row inside its own debounce window and pushes the snapshot back,
    // so one change is one call and nothing here tracks dirty state.
    function putArgs(p) {
        const args = { id: p.id, mode: p.mode, name: p.name, position: p.position | 0 };
        // Absent payload = rename/reorder only: the editor never fetched this
        // row, and writing the empty cache back would erase it.
        if (root.hasValues(p.id))
            args.payload = root.valuesOf(p.id);
        return args;
    }

    function persist(id) {
        const p = root.byId(id);
        if (p)
            Store.call("profiles.put", root.putArgs(p));
    }

    // ── first-run seeding + migration of the old decor word ──────────────
    function presetValues(mode, square) {
        const v = root.defaults();
        v.gaps = !square;
        v.corners = !square;
        v.barFloating = !square;
        // The old profiles: "lite" (saver, ultra performance) zeroed shadows,
        // animations and the border opacity; the saver additionally locked blur
        // and transparency.
        if (mode === "power-saver" || (mode === "performance" && square)) {
            v.animations = false;
            v.shadows = false;
            v.borderOpacity = false;
        }
        if (mode === "power-saver") {
            v.blur = false;
            v.transparency = false;
        }
        return v;
    }

    function seedArgs() {
        const decor = root._decor === "square" ? "square" : "rounded";
        const names = {
            "power-saver": ["ultra power saver", "moderate"],
            "balanced": ["productivity", "normal"],
            "performance": ["ultra performance", "smooth"]
        };
        const profiles = [];
        const selection = {};
        for (const mode of ["power-saver", "balanced", "performance"]) {
            const order = decor === "square" ? [true, false] : [false, true];
            for (let i = 0; i < order.length; i++) {
                const square = order[i];
                profiles.push({
                    id: "seed-" + mode + "-" + (square ? "square" : "rounded"),
                    mode: mode,
                    name: names[mode][square ? 0 : 1],
                    position: i,
                    payload: root.presetValues(mode, square)
                });
            }
            // The migrated old choice is both first (mode switch) and selected.
            selection[mode] = "seed-" + mode + "-" + decor;
        }
        return { profiles: profiles, selection: selection };
    }

    function seed() {
        // `_seeding` is never cleared on a FAILED call (Store drops the
        // callback), so a broken DB gets one attempt per shell run instead of
        // retrying on every reload.
        if (root._seeding || root._seeded || !root._decorReady)
            return;
        root._seeding = true;
        Store.call("profiles.seed", root.seedArgs(), d => {
            root._seeding = false;
            root._seeded = d.seeded === true;
            // The decoration word is dead: profiles own the look now. The unlink
            // is qsnative's (`state.drop`, whitelisted cache name) — no `rm -f`
            // fork, and no path from QML.
            Store.rpc("state.drop", { name: "power-decor" });
            root.gotRows(d);
        });
    }

    // Legacy one-shot migration input (~/.cache/power-decor, deleted right
    // after the first seed). Absent on every later boot, which is not an error
    // worth a warning.
    FileView {
        id: decorView
        path: root.decorPath
        printErrors: false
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
