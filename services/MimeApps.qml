pragma Singleton

import QtQuick
import Quickshell

// System MIME database + default-application routing (XDG).
//
// Universe = ALL mime types: /usr/share/mime/types union every MimeType=
// declared by installed desktop files (this also pulls in x-scheme-handler/*
// and other types the freedesktop db never lists). Each row carries a plain-English
// description (first <comment> from the mime XML), filename extensions
// (globs2), installed handlers, and the system default (mimeinfo.cache).
// Quickshell's DesktopEntry exposes no MimeType property, so handlers are
// parsed from the desktop files directly by qsnative.
//
// Index AND the mimeapps.list read/write live in qsnative (src/mime.rs, ops
// `mime.index` / `mime.setDefault` / `mime.resetDefault`) and arrive over the
// store's request/response socket. This file used to embed ~100 lines of
// Python in a QML string array and fork `python3 -c` on every tab open, plus
// two more inline scripts to patch the file. Every write answers with the
// defaults it just parsed, so nothing re-reads the file and the half that
// writes can never disagree with the half that reads.
// Search is tokenized AND with relevance ranking: exact extension / mime
// subtype first, then prefixes, then description words, then the current
// default app's name; ties prefer more handlers, then alphabetical.
Singleton {
    id: root

    // Full index. Plain data only: {mime, group, desc, exts[], handlers[],
    // sysDefault}. Handler names/icons resolve live via entryById at render
    // time (never stored — DesktopEntry objects churn on rescan).
    property var entries: []
    property bool ready: false

    // mime -> desktop id, from mimeapps.list [Default Applications].
    property var userDefaults: ({})

    // Filter state (owned here so the row delegates stay dumb).
    property string query: ""
    property string groupFilter: "all"

    readonly property int totalCount: entries.length

    readonly property var chips: ["all", "text", "image", "audio", "video", "application", "font", "model", "other"]

    function groupOf(mime) {
        const top = String(mime || "").split("/")[0];
        return ["text", "image", "audio", "video", "application", "font", "model"].indexOf(top) !== -1 ? top : "other";
    }

    function setQuery(t) {
        if (t === root.query)
            return;
        root.query = t;
    }

    function setGroup(g) {
        if (g === root.groupFilter)
            return;
        root.groupFilter = g;
    }

    // Which row's combo is open (mime, "" = none). Owned here so opening
    // one row closes the others, clicks outside close it, and the list can
    // lock its own scrolling while a dropdown is out.
    property string openCombo: ""

    function toggleCombo(mime) {
        root.openCombo = root.openCombo === mime ? "" : mime;
    }

    function closeCombo() {
        root.openCombo = "";
    }

    // Max rows a search ever instantiates (delegate perf). The unfiltered
    // browse list is uncapped, like before.
    readonly property int resultLimit: 400

    readonly property var filtered: {
        const rawQ = root.query.trim().toLowerCase();
        const g = root.groupFilter;
        // Depend on these so the list re-evaluates when defaults/handlers change.
        const list = root.entries;
        root.userDefaults;
        root.entryById;
        const toks = rawQ === "" ? [] : rawQ.split(/\s+/).filter(t => t !== "");
        const scored = [];
        for (const e of list) {
            if (g !== "all" && e.group !== g)
                continue;
            let score = 0;
            if (toks.length > 0) {
                score = root.matchScore(e, toks);
                if (score < 0)
                    continue;
            }
            scored.push([score, e]);
        }
        scored.sort((a, b) => (a[0] - b[0])
            || (b[1].handlers.length - a[1].handlers.length)
            || (a[1].mime < b[1].mime ? -1 : a[1].mime > b[1].mime ? 1 : 0));
        const cap = toks.length > 0 ? root.resultLimit : scored.length;
        return scored.slice(0, cap).map(s => s[1]);
    }

    // AND over tokens; -1 when any token matches nothing. Lower is better.
    function matchScore(e, toks) {
        let total = 0;
        for (const t of toks) {
            const s = root.tokenScore(e, t);
            if (s < 0)
                return -1;
            total += s;
        }
        return total;
    }

    // One token, best-field-wins: an exact extension ("txt") or mime
    // subtype ("csv" = text/csv) outranks every substring hit, so the
    // obvious type floats above alphabetical neighbours like
    // application/x-extension-txt. Description word-prefix beats an inner
    // substring; the current default app's name is a last resort.
    function tokenScore(e, t) {
        const mime = String(e.mime || "").toLowerCase();
        const slash = mime.indexOf("/");
        const sub = slash !== -1 ? mime.slice(slash + 1) : mime;
        for (const x of (e.exts || [])) {
            if (String(x).toLowerCase() === t)
                return 0;
        }
        if (mime === t || sub === t)
            return 0;
        for (const x of (e.exts || [])) {
            if (String(x).toLowerCase().startsWith(t))
                return 10;
        }
        if (mime.startsWith(t) || sub.startsWith(t))
            return 11;
        for (const x of (e.exts || [])) {
            if (String(x).toLowerCase().indexOf(t) !== -1)
                return 20;
        }
        if (mime.indexOf(t) !== -1)
            return 21;
        const desc = String(e.desc || "").toLowerCase();
        const words = desc.split(/[^a-z0-9]+/);
        for (const w of words) {
            if (w !== "" && w.startsWith(t))
                return 30;
        }
        if (desc.indexOf(t) !== -1)
            return 40;
        if (root.appName(root.effectiveOf(e)).toLowerCase().indexOf(t) !== -1)
            return 50;
        return -1;
    }

    function effectiveOf(e) {
        if (!e)
            return "";
        const u = root.userDefaults[e.mime];
        if (u && u !== "")
            return u;
        return e.sysDefault || "";
    }

    function hasUserDefault(mime) {
        const u = root.userDefaults[mime];
        return u !== undefined && u !== "";
    }

    function prettyId(id) {
        let s = String(id || "");
        if (s.endsWith(".desktop"))
            s = s.slice(0, -8);
        return s;
    }

    function appName(id) {
        if (!id)
            return "";
        const e = root.entryById[id];
        if (e && e.name)
            return e.name;
        return root.prettyId(id);
    }

    function appIcon(id) {
        if (!id)
            return "";
        const e = root.entryById[id];
        if (e && e.icon)
            return Quickshell.iconPath(e.icon, true);
        return "";
    }

    // ── Desktop-entry index (for live names/icons) ──
    readonly property var apps: DesktopEntries.applications.values
    property var entryById: ({})

    function rebuildEntries() {
        const map = {};
        for (const e of root.apps) {
            if (e && e.id)
                map[e.id] = e;
        }
        root.entryById = map;
    }

    Timer {
        id: rebuildTimer
        interval: 250
        repeat: false
        onTriggered: root.rebuildEntries()
    }
    onAppsChanged: rebuildTimer.restart()

    // ── Full MIME index (qsnative `mime.index`) ──
    // Deliberately NOT started at shell boot: the walk reads ~1100 XML files
    // and only the settings window's MIME tab uses the result. SettingsWindow
    // calls this when that tab is opened, so the boot path stays free of it.
    property bool loading: false

    function ensureIndex() {
        root.rebuildEntries();
        if (root.ready || root.loading)
            return;
        root.loading = true;
        Store.rpc("mime.index", {}, d => {
            root.loading = false;
            root.applyIndex(d);
        });
    }

    // `rows` are plain data (Rust already resolved everything that needs the
    // filesystem); the group is the one thing derived at render time.
    function applyIndex(d) {
        const out = [];
        for (const r of ((d && d.rows) || [])) {
            if (!r || String(r.mime || "").indexOf("/") === -1)
                continue;
            out.push({
                mime: r.mime,
                group: root.groupOf(r.mime),
                desc: r.desc !== "" ? r.desc : r.mime,
                exts: r.exts || [],
                handlers: r.handlers || [],
                sysDefault: r.sysDefault || ""
            });
        }
        root.entries = out;
        root.userDefaults = (d && d.defaults) || {};
        root.ready = true;
    }

    // ── Writes (qsnative `mime.setDefault` / `mime.resetDefault`) ──
    // Rust edits [Default Applications] line-preservingly (set) or drops the
    // type's line (reset, which xdg-mime cannot express) and answers with the
    // defaults it just parsed. No optimistic update: a socket round trip is
    // ~0.2 ms, so the UI can simply wait for the truth instead of guessing and
    // then correcting itself.
    function setDefault(mime, id) {
        if (!mime || !id)
            return;
        Store.rpc("mime.setDefault", { mime: mime, id: id }, d => {
            if (d && d.defaults)
                root.userDefaults = d.defaults;
        });
    }

    function resetDefault(mime) {
        if (!mime)
            return;
        Store.rpc("mime.resetDefault", { mime: mime }, d => {
            if (d && d.defaults)
                root.userDefaults = d.defaults;
        });
    }

    function entryFor(mime) {
        for (const e of root.entries) {
            if (e.mime === mime)
                return e;
        }
        return null;
    }

    Component.onCompleted: {
        // Cheap desktop-entry map only. The expensive MIME index is lazy
        // (ensureIndex, called by the settings window's MIME tab).
        root.rebuildEntries();
    }
}
