pragma Singleton

import QtQuick
import Quickshell

// Front end for veyra's `agents.` ops: the Hermes SQLite store and omp's JSONL
// session files.
//
// This singleton owns DISPLAY state only. Reading the stores and spawning
// terminals live in veyra/src/agents.rs; nothing here opens a database or
// starts a process. Session arrays are deliberately dropped on `release()`
// (the panel calls it when it deactivates) so a panel that stays closed for
// hours does not pin two session lists in RAM — the next open re-reads them.
Singleton {
    id: root

    // Newest first, as veyra returns them.
    property var hermesSessions: []
    property var ompSessions: []
    property bool loading: false
    property string error: ""

    // True while the panel is visible. Gates every refresh: a closed panel
    // must not wake the daemon.
    property bool active: false

    // Last cwd used by any open/new action. The sessions form prefills from
    // this so creating another session in the same repo is one Enter.
    property string lastCwd: Quickshell.env("HOME") || ""

    // Stale-reply guard: a refresh started after another one supersedes it.
    property int _seq: 0
    property bool _hermesDone: false
    property bool _ompDone: false

    function refresh(): void {
        if (!Store.ready) {
            root.loading = false;
            root.error = "veyra is not running";
            return;
        }
        const seq = ++root._seq;
        root.loading = true;
        root.error = "";
        root._hermesDone = false;
        root._ompDone = false;
        watchdog.restart();

        Store.rpc("agents.hermes.list", { limit: 60 }, d => {
            if (seq !== root._seq)
                return;
            root.hermesSessions = d.sessions || [];
            root._hermesDone = true;
            root._maybeDone(seq);
        });
        Store.rpc("agents.omp.list", { limit: 60 }, d => {
            if (seq !== root._seq)
                return;
            root.ompSessions = d.sessions || [];
            root._ompDone = true;
            root._maybeDone(seq);
        });
    }

    function _maybeDone(seq) {
        if (seq === root._seq && root._hermesDone && root._ompDone) {
            root.loading = false;
            watchdog.stop();
        }
    }

    // Called by the panel when it deactivates: free the two lists.
    function release(): void {
        root._seq++;
        root.hermesSessions = [];
        root.ompSessions = [];
        root.loading = false;
        root.error = "";
        root._hermesDone = false;
        root._ompDone = false;
        watchdog.stop();
    }

    function newHermes(cwd, title) {
        const dir = String(cwd || "").trim();
        if (dir !== "")
            root.lastCwd = dir;
        Store.rpc("agents.hermes.new", {
            cwd: dir,
            title: String(title || "").trim(),
            yolo: true
        });
    }

    function deleteHermes(id) {
        if (!id)
            return;
        Store.rpc("agents.hermes.delete", { id: String(id) }, () => root.refresh());
    }

    function openHermes(id) {
        if (!id)
            return;
        for (const s of root.hermesSessions) {
            if (s.id === id && s.cwd) {
                root.lastCwd = s.cwd;
                break;
            }
        }
        Store.rpc("agents.hermes.open", { id: String(id) });
    }

    function newOmp(cwd) {
        const dir = String(cwd || "").trim();
        if (dir !== "")
            root.lastCwd = dir;
        Store.rpc("agents.omp.new", { cwd: dir });
    }

    function openOmp(id, cwd) {
        if (!id)
            return;
        const dir = String(cwd || "").trim();
        if (dir !== "")
            root.lastCwd = dir;
        Store.rpc("agents.omp.open", { id: String(id), cwd: dir });
    }

    function deleteOmp(path) {
        if (!path)
            return;
        Store.rpc("agents.omp.delete", { path: String(path) }, () => root.refresh());
    }

    // ── formatting helpers (panel rows) ─────────────────────────────────
    function age(seconds) {
        const s = Number(seconds) || 0;
        if (!(s > 0))
            return "";
        const delta = Date.now() / 1000 - s;
        if (delta < 0)
            return "now";
        if (delta < 60)
            return "now";
        if (delta < 3600)
            return Math.floor(delta / 60) + "m";
        if (delta < 86400)
            return Math.floor(delta / 3600) + "h";
        return Math.floor(delta / 86400) + "d";
    }

    function bytes(n) {
        const v = Number(n) || 0;
        if (v >= 1073741824)
            return (v / 1073741824).toFixed(1) + "G";
        if (v >= 1048576)
            return Math.round(v / 1048576) + "M";
        if (v >= 1024)
            return Math.round(v / 1024) + "K";
        return v + "B";
    }

    function cost(value) {
        const v = Number(value) || 0;
        return v > 0 ? "$" + v.toFixed(2) : "";
    }

    // A reply that never lands (daemon restart, dropped op) must not leave the
    // panel spinning forever; the lists are re-readable, so fail open.
    Timer {
        id: watchdog
        interval: 4000
        repeat: false
        running: false
        onTriggered: root.loading = false
    }
}
