pragma Singleton

import QtQuick
import Quickshell
import qs.services

// System MIME database + default-application routing (XDG) — front end.
//
// The universe (every mime type in /usr/share/mime/types union every
// MimeType= declared by an installed desktop entry), the token scorer, the
// ranking and the mimeapps.list read/write all live in qsnative's `mime` module
// (qsnative/src/mime.rs). This file sends {query, group} and renders the page it
// gets back: no index, no scorer, no O(n) lookups in the shell process.
//
// The index is built on the first query and dropped by `mime.release` when the
// settings window hides — the ~1400-row snapshot must not outlive the panel.
// Handler names/icons stay here: they are Quickshell's DesktopEntry data, not
// file data, so rows carry ids only.
//
// One query in flight; a keystroke while it runs only updates the queued string.
Singleton {
    id: root

    // Current page, best first: {mime,group,desc,exts[],handlers[],sysDefault,
    // userDefault}. Plain data, rendered as-is.
    property var rows: []
    // Matches, not rows: a search page is capped, the count stays honest.
    property int total: 0
    // Chip vocabulary, owned by the scorer's side so the two cannot disagree.
    property var groups: ["all"]
    property bool ready: false
    property string error: ""

    // Filter state (owned here so the row delegates stay dumb).
    property string query: ""
    property string groupFilter: "all"

    // Which row's combo is open (mime, "" = none). Owned here so opening one
    // row closes the others, clicks outside close it, and the list can lock its
    // own scrolling while a dropdown is out.
    property string openCombo: ""

    function setQuery(t) {
        if (t === root.query)
            return;
        root.query = t;
        root.request();
    }

    function setGroup(g) {
        if (g === root.groupFilter)
            return;
        root.groupFilter = g;
        root.request();
    }

    function toggleCombo(mime) {
        root.openCombo = root.openCombo === mime ? "" : mime;
    }

    function closeCombo() {
        root.openCombo = "";
    }

    // ── lifecycle ──
    // Called by the settings window when its MIME tab is opened.
    function open() {
        root.rebuildEntries();
        root.request();
    }

    // Called when the settings window hides or the tab moves away: the daemon
    // frees the index, the shell frees the page.
    function release() {
        root.closeCombo();
        root.rows = [];
        root.total = 0;
        root.ready = false;
        root.error = "";
        root._inFlight = false;
        root._pending = null;
        watchdog.stop();
        if (Store.ready)
            Store.rpc("mime.release", {});
    }

    // ── query pipeline ──
    property bool _inFlight: false
    property int _requestId: 0
    // Latest query typed while a request was running; null = nothing queued.
    property var _pending: null

    function request() {
        if (!Settings.visible)
            return;
        if (!Store.ready) {
            root.error = "qsnative is not running";
            return;
        }
        if (root._inFlight) {
            root._pending = { query: root.query, group: root.groupFilter };
            return;
        }
        root.send(root.query, root.groupFilter);
    }

    function send(query, group) {
        root._inFlight = true;
        const id = ++root._requestId;
        watchdog.restart();
        Store.rpc("mime.query", { request_id: id, query: query, group: group, limit: 400 },
                  d => root.received(id, d));
    }

    function received(id, d) {
        watchdog.stop();
        root._inFlight = false;
        // An answer older than the latest request is dropped; the queued query
        // is always drained, since it is the newest thing the user asked for.
        if (id === root._requestId && d && Array.isArray(d.rows)) {
            root.rows = d.rows;
            root.total = d.total || 0;
            if (Array.isArray(d.groups) && d.groups.length > 0)
                root.groups = d.groups;
            root.ready = true;
            root.error = "";
        }
        const next = root._pending;
        root._pending = null;
        if (next && (next.query !== root.query || next.group !== root.groupFilter))
            root.send(next.query, next.group);
    }

    // A daemon that dies mid-query must not leave the tab on "indexing…".
    Timer {
        id: watchdog
        interval: 2000
        repeat: false
        onTriggered: {
            root._inFlight = false;
            root._pending = null;
            root.error = "no answer from qsnative";
        }
    }

    // The settings window is destroyed on hide, so the singleton is the only
    // thing that can still free the index.
    Connections {
        target: Settings
        function onVisibleChanged() {
            if (!Settings.visible)
                root.release();
        }
    }

    // ── writes (qsnative `mime.setDefault` / `mime.resetDefault`) ──
    // Rust edits [Default Applications] line-preservingly (set) or drops the
    // type's line (reset, which xdg-mime cannot express). The refreshed page is
    // one query away (~0.2 ms), so there is no optimistic patch to undo.
    function setDefault(mime, id) {
        if (!mime || !id)
            return;
        Store.rpc("mime.setDefault", { mime: mime, id: id }, root.request);
    }

    function resetDefault(mime) {
        if (!mime)
            return;
        Store.rpc("mime.resetDefault", { mime: mime }, root.request);
    }

    // ── Desktop-entry index (for live handler names/icons) ──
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

    Component.onCompleted: root.rebuildEntries()
}
