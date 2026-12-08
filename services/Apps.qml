pragma Singleton
import QtQuick
import Quickshell
import qs.services

// The daemon's application index, for panels that need a name/icon list.
//
// Quickshell's own `DesktopEntries` only reads `$XDG_DATA_HOME/applications`
// and `$XDG_DATA_DIRS/applications`, so a flatpak app is invisible to it
// whenever the session did not export `~/.local/share/flatpak/exports/share`
// before the shell started. The daemon appends the flatpak export dirs
// explicitly (veyra/src/desktop/index.rs), so anything that lists or names
// applications reads the daemon's index instead — one source of truth, the
// same one the launcher already launches from.
//
// One query for the whole index, cached; `load()` is cheap to call on every
// panel open because a loaded list costs nothing.
Singleton {
    id: root
    // Name-ordered rows, as the daemon sends them:
    // {id,name,icon,startupClass,command,workingDirectory,runInTerminal,
    // noDisplay}. `include_hidden` keeps `NoDisplay=true` entries (URL
    // handlers and the like): they must stay nameable for the MIME page, and
    // pickers that show apps filter them out with `noDisplay`.
    property var all: []
    property var byId: ({})
    property bool loaded: false
    property bool _loading: false

    function load() {
        if (root._loading || root.loaded)
            return;
        root._loading = true;
        Store.rpc("desktop.query",
                  { request_id: 0, query: "", limit: 1000, include_hidden: true }, d => {
            root._loading = false;
            const rows = (d && Array.isArray(d.rows)) ? d.rows : [];
            // Daemon down or cold: keep whatever we had, retry on the next open.
            if (rows.length === 0)
                return;
            const map = {};
            for (const r of rows)
                map[r.id] = r;
            root.byId = map;
            root.all = rows;
            root.loaded = true;
        });
    }

    function get(id) {
        return root.byId[String(id || "")] || null;
    }

    // Window/app identifiers are not ids: niri reports a flatpak app as
    // `moe.kopuz.kopuz`, a native one as `kitty`, hyprland as its own class.
    // Match the id, the id without `.desktop`, the startup class, or the tail
    // after the last dot.
    function find(name) {
        const n = String(name || "");
        if (n === "")
            return null;
        const lower = n.toLowerCase();
        const direct = root.byId[n] || root.byId[n + ".desktop"];
        if (direct)
            return direct;
        for (const id in root.byId) {
            const e = root.byId[id];
            if (String(e.startupClass || "").toLowerCase() === lower)
                return e;
            const bare = id.endsWith(".desktop") ? id.slice(0, -8) : id;
            const tail = bare.slice(bare.lastIndexOf(".") + 1);
            if (bare.toLowerCase() === lower || tail.toLowerCase() === lower)
                return e;
        }
        return null;
    }

    function iconFor(name) {
        const e = root.find(name);
        return (e && e.icon) ? String(e.icon) : "";
    }

    function release() {
        root.all = [];
        root.byId = ({});
        root.loaded = false;
    }
}
