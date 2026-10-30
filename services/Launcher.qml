pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Application index for the launcher.
//
// The entry list comes from Quickshell's own `DesktopEntries` index, which
// already gathers every `Type=Application` desktop file from all XDG data dirs
// and keeps itself up to date via file watchers — so a newly installed app
// shows up without any rescanning on our side.
//
// Ranking is done by the real fzf binary (`--filter`, non-interactive). The
// candidate list is passed as a positional shell argument, never interpolated
// into the script, so application names/Exec lines cannot inject anything.
Singleton {
    id: root

    // Snapshot of every application entry. `values` keeps the binding reactive.
    readonly property var apps: DesktopEntries.applications.values

    // Current ordered matches (best first). The panel renders these.
    property var results: []
    property string query: ""
    // True while the panel is on screen. Results are only computed then;
    // see release().
    property bool panelOpen: false
    // One-shot Mullvad bypass, armed by ctrl+enter in the panel and consumed by
    // that launch. Persistent per-app rules live in Settings.mullvadBypass.
    property bool bypassOnce: false
    // True while ctrl is held in the open panel: the rows show the bypass
    // marker then, because ctrl+enter launches outside the tunnel.
    property bool ctrlHeld: false
    property int selectedIndex: 0

    readonly property int count: results.length
    readonly property bool filtering: filterProc.running

    // id -> entry, rebuilt whenever the desktop index changes.
    property var entryById: ({})
    // Every app, alphabetically — used directly for an empty query (fzf does
    // not preserve input order for empty queries) and as fzf's input.
    property var appsSorted: []
    property string tsv: ""

    // Extra searchable tokens beyond the display name: the exec binary name
    // (so "nautilus" finds Files) and the app-id tail (flatpak-style
    // commands). Deliberately nothing else — genericName/keywords/comment are
    // long free text and let fuzzy matching scatter-match unrelated apps.
    function searchTokens(entry) {
        const out = [];
        const push = s => {
            const t = String(s === undefined || s === null ? "" : s).trim();
            if (t !== "" && out.indexOf(t) === -1)
                out.push(t);
        };
        const wrappers = ["sh", "bash", "dash", "env", "flatpak", "snap", "nohup", "run"];
        const cmd = entry.command || [];
        for (const tok of cmd) {
            const s = String(tok || "");
            if (s === "" || s.startsWith("-") || s.startsWith("%"))
                continue;
            const base = s.substring(s.lastIndexOf("/") + 1);
            if (base === "" || wrappers.indexOf(base) !== -1)
                continue;
            push(base);
            if (out.length >= 2)
                break;
        }
        const tail = String(entry.id || "").split(/[.\/]/).pop();
        if (tail && tail !== entry.id)
            push(tail);
        return out;
    }

    function rebuild() {
        const map = ({});
        const lines = [];

        for (const e of root.apps) {
            if (!e || !e.id)
                continue;
            map[e.id] = e;
            lines.push({
                id: e.id,
                name: e.name || e.id,
                line: sanitize(e.id) + "\t" + sanitize(e.name || e.id)
                    + "\t" + sanitize(root.searchTokens(e).join(" "))
            });
        }

        lines.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));

        root.entryById = map;
        root.appsSorted = lines.map(l => map[l.id]);
        root.tsv = lines.map(l => l.line).join("\n");
        root.refilter();
    }

    // ── Usage history (SQLite) ──
    // Launches are counted per application id and persisted in the shared
    // notifications.db (separate table). With no query the launcher lists the
    // used apps first, most-used first, then the rest alphabetically.
    property var usageById: ({})

    readonly property string dbPath: {
        const home = Quickshell.env("HOME") || "";
        return home + "/.config/quickshell/notifications.db";
    }

    function sqlQuote(value) {
        const s = value === undefined || value === null ? "" : String(value);
        return "'" + s.replace(/'/g, "''") + "'";
    }

    // Empty-query list: used apps by descending count (ties: name), then the
    // untouched apps in their existing alphabetical order.
    function rankedApps() {
        const used = [];
        const rest = [];
        for (const e of root.appsSorted) {
            if ((root.usageById[e.id] || 0) > 0)
                used.push(e);
            else
                rest.push(e);
        }
        used.sort((a, b) => (root.usageById[b.id] || 0) - (root.usageById[a.id] || 0)
            || (a.name || a.id).toLowerCase().localeCompare((b.name || b.id).toLowerCase()));
        return used.concat(rest);
    }

    function recordUsage(id) {
        if (!id)
            return;
        const next = Object.assign({}, root.usageById);
        next[id] = (next[id] || 0) + 1;
        root.usageById = next;

        const sql = "PRAGMA busy_timeout=3000;"
            + "INSERT INTO launcher_usage(app_id,count,last_used) VALUES("
            + root.sqlQuote(id) + ",1," + Date.now() + ")"
            + " ON CONFLICT(app_id) DO UPDATE SET count=count+1,last_used=excluded.last_used;";

        if (!root.usageReady || usageProc.running)
            root.pendingUsage = sql;
        else
            root.runUsage(sql);
    }

    property string pendingUsage: ""

    function runUsage(sql) {
        usageProc.command = ["sqlite3", root.dbPath, sql];
        usageProc.running = true;
    }

    function sanitize(value) {
        return String(value === undefined || value === null ? "" : value)
            .replace(/\t/g, " ").replace(/\n/g, " ");
    }

    // Called by the panel once it has closed: drop the result list (delegates
    // and icons go with it) and stop any fzf run. The index (appsSorted,
    // entryById, tsv) stays so the next open is instant.
    function release() {
        filterProc.running = false;
        root.dirty = false;
        root.results = [];
        root.selectedIndex = 0;
        root.ctrlHeld = false;
    }

    function setQuery(text) {
        if (text === root.query)
            return;
        root.query = text;
        root.selectedIndex = 0;
        root.refilter();
    }

    // Used when the panel opens: empty query, first item selected.
    function reset() {
        root.query = "";
        root.selectedIndex = 0;
        root.bypassOnce = false;
        root.ctrlHeld = false;
        root.refilter();
    }

    // ── fzf ranking ──
    // The list is small (~hundreds of lines), so one fork per (debounced)
    // keystroke is cheap; a dirty flag re-runs the newest query when the
    // previous run has not exited yet.
    property string pendingQuery: ""
    property bool dirty: false

    function refilter() {
        if (!root.panelOpen)
            return;
        // Empty query: most-used first, then alphabetical, no fork needed.
        if (root.query === "") {
            root.results = root.rankedApps();
            root.selectedIndex = 0;
            return;
        }
        if (root.filterProcBusy) {
            root.dirty = true;
            return;
        }
        root.runFilter(root.query);
    }

    readonly property bool filterProcBusy: filterProc.running

    function runFilter(text) {
        root.pendingQuery = text;
        // ponytail: whole list goes through argv (Linux caps a single arg at
        // ~128 KB); at ~700 apps this would need a temp file instead.
        filterProc.command = [
            "sh", "-c",
            "printf %s \"$1\" | fzf --filter=\"$2\" --delimiter=\"$3\" --nth=2.. --tiebreak=index | cut -f1",
            "sh", root.tsv, text, "\t"
        ];
        filterProc.running = true;
    }

    function applyResults(text) {
        if (!root.panelOpen)
            return;
        const ids = String(text).split("\n").filter(l => l.length > 0);
        const out = [];
        for (const id of ids) {
            const e = root.entryById[id];
            if (e)
                out.push(e);
        }
        root.results = out;
        if (root.selectedIndex >= out.length)
            root.selectedIndex = Math.max(0, out.length - 1);
    }

    Process {
        id: filterProc
        running: false
        command: ["true"]
        stdout: StdioCollector {
            onStreamFinished: root.applyResults(this.text)
        }
        onExited: {
            if (root.dirty) {
                root.dirty = false;
                Qt.callLater(() => root.runFilter(root.query));
            }
        }
    }

    // ── Selection / launching ──
    function select(index) {
        if (root.count === 0)
            return;
        root.selectedIndex = ((index % root.count) + root.count) % root.count;
    }

    function move(delta) {
        root.select(root.selectedIndex + delta);
    }

    function current() {
        return root.selectedIndex >= 0 && root.selectedIndex < root.count
            ? root.results[root.selectedIndex] : null;
    }

    // Resolve the user's terminal once, lazily (TERMINAL env, else a few
    // known emulators). DesktopEntry.execute() deliberately ignores
    // `runInTerminal`, so Terminal=true apps (btop, yazi, …) would run with
    // no tty and die — we do the wrapping ourselves.
    property string terminal: ""

    Process {
        id: terminalProc
        // Started by ensureReady() on the first panel open, not at boot: it is
        // a shell fork whose result is only needed when launching a terminal
        // app.
        running: false
        command: ["sh", "-c",
            'for t in "$TERMINAL" kitty foot alacritty wezterm ghostty xterm; do '
            + '[ -n "$t" ] && command -v "$t" >/dev/null && { command -v "$t"; exit 0; }; done']
        stdout: StdioCollector {
            onStreamFinished: root.terminal = this.text.trim()
        }
    }

    // WM classes this entry may run under (lowercased).
    function classCandidates(entry) {
        const out = [];
        if (!entry)
            return out;
        for (const v of [entry.startupClass, entry.name, entry.id]) {
            if (v) {
                const s = String(v).toLowerCase();
                if (out.indexOf(s) === -1)
                    out.push(s);
            }
        }
        return out;
    }

    // Opaque window keys (Hyprland address / niri window id) of every window
    // whose app class matches this entry, via the session backend.
    function matchingKeys(entry) {
        if (!Session.ops)
            return [];
        return Session.ops.windowKeys(root.classCandidates(entry));
    }

    function focusKey(key) {
        if (key && Session.ops)
            Session.ops.focusKey(String(key));
    }

    // After a launch, if the app opened no new window but one was already
    // alive, that app refused to open a second instance (Telegram, Throne,
    // Snapshot, dankcalendar, …) — raise the existing one.
    //
    // This needs no desktop-file metadata (Throne declares neither
    // SingleMainWindow nor StartupWMClass), so it is the single global
    // mechanism for every app. Focusing immediately cannot work: the popup
    // still owns its Hyprland focus grab, and the grab's restore-to-previous
    // overrides an immediate dispatch. So we spawn, then poll — cancel the
    // moment a new window shows up (multi-window apps), otherwise focus the
    // pre-existing window once the poll window elapses.
    property var pendingLaunch: null

    Timer {
        id: launchWatchTimer
        interval: 250
        repeat: true
        onTriggered: root.pollLaunch()
    }

    readonly property int launchWatchMs: 1500

    function pollLaunch() {
        const p = root.pendingLaunch;
        if (!p) {
            launchWatchTimer.stop();
            return;
        }

        const after = root.matchingKeys(p.entry);
        const fresh = after.filter(a => p.before.indexOf(a) === -1);
        if (fresh.length > 0) {
            // A new window appeared: the app allows multiple instances.
            root.pendingLaunch = null;
            launchWatchTimer.stop();
            return;
        }

        if (Date.now() - p.startedAt < root.launchWatchMs)
            return;

        // No new window within the window and the app had one already: it
        // refuses a second instance, so raise the existing one.
        root.pendingLaunch = null;
        launchWatchTimer.stop();
        if (p.before.length > 0)
            root.focusKey(p.before[0]);
    }

    // ── split tunneling ──
    // A bypassed app is started as `mullvad-exclude <Exec>`: the process (and
    // everything it spawns) is placed outside the tunnel by the setuid helper.
    // The daemon only remembers PIDs, so the rule itself has to live here.
    function isBypassed(entry) {
        return !!entry && Settings.mullvadBypass.indexOf(entry.id) !== -1;
    }

    // Only wrap when the CLI exists: a removed mullvad must never make an app
    // fail to launch.
    function bypassFor(target) {
        if (!target || !Mullvad.available)
            return false;
        // The one-shot (ctrl+enter) is NOT gated by Settings.mullvadBypassEnabled:
        // that switch turns off the persistent app RULES only.
        return root.bypassOnce
            || (Settings.mullvadBypassEnabled && root.isBypassed(target));
    }

    function spawn(target) {
        const wrap = root.bypassFor(target) ? ["mullvad-exclude"] : [];
        if (target.runInTerminal && target.command && target.command.length > 0) {
            const term = root.terminal || "xterm";
            Quickshell.execDetached({
                command: wrap.concat([term, "-e"]).concat(target.command),
                workingDirectory: target.workingDirectory
            });
        } else if (target.command && target.command.length > 0) {
            Quickshell.execDetached({
                command: wrap.concat(target.command),
                workingDirectory: target.workingDirectory
            });
        } else {
            // No argv to wrap (DesktopEntry.execute spawns internally).
            target.execute();
        }
    }

    function launch(entry) {
        const target = entry === undefined ? root.current() : entry;
        if (!target)
            return;

        root.recordUsage(target.id);

        // Snapshot the app's live windows, then spawn. If a second instance is
        // refused (Telegram, Throne, Snapshot, dankcalendar, …) no new window
        // appears and we focus the one that was already there. Focusing
        // immediately is unreliable: the popup still owns its Hyprland focus
        // grab and the restore-to-previous-window overrides our dispatch, so
        // the decision always happens after this timer, once the panel is gone.
        const before = root.matchingKeys(target);
        root.spawn(target);
        root.bypassOnce = false;
        root.pendingLaunch = {
            entry: target,
            before: before,
            startedAt: Date.now()
        };
        launchWatchTimer.restart();
    }

    // Usage table in the shared DB (idempotent; busy_timeout avoids transient
    // "database is locked" when the notification writer holds the file).
    // Schema + read run as ONE sqlite3 fork, and only when the launcher is
    // first opened (boot used to pay for them before the bar was visible).
    property bool usageReady: false

    function ensureUsageSchema() {
        // No `PRAGMA busy_timeout` in the SQL: under `-json` sqlite3 prints a
        // separate array per statement, so the pragma row would prefix the
        // SELECT array and JSON.parse() would drop every count. `.timeout`
        // (via -cmd) prints nothing.
        usageSchemaProc.command = ["sqlite3", "-cmd", ".timeout 3000", "-json", root.dbPath,
            "CREATE TABLE IF NOT EXISTS launcher_usage ("
            + "app_id TEXT PRIMARY KEY,"
            + "count INTEGER NOT NULL DEFAULT 0,"
            + "last_used INTEGER NOT NULL DEFAULT 0);"
            + "SELECT app_id,count FROM launcher_usage;"];
        usageSchemaProc.running = true;
    }

    function applyUsage(text) {
        let rows = [];
        try { rows = JSON.parse(String(text || "").trim() || "[]"); } catch (e) { rows = []; }
        const map = ({});
        for (const r of rows) {
            if (r && r.app_id)
                map[r.app_id] = typeof r.count === "number" ? r.count : 0;
        }
        root.usageById = map;
        root.refilter();
    }

    Process {
        id: usageSchemaProc
        running: false
        command: ["true"]
        stdout: StdioCollector {
            onStreamFinished: root.applyUsage(this.text)
        }
        onExited: {
            root.usageReady = true;
            if (root.pendingUsage !== "") {
                const sql = root.pendingUsage;
                root.pendingUsage = "";
                Qt.callLater(() => root.runUsage(sql));
            }
        }
    }

    Process {
        id: usageProc
        running: false
        command: ["true"]
        onExited: {
            if (root.pendingUsage !== "") {
                const sql = root.pendingUsage;
                root.pendingUsage = "";
                Qt.callLater(() => root.runUsage(sql));
            }
        }
    }

    // `DesktopEntries.applications` fills in one entry at a time and notifies
    // per entry, so rebuilding directly would re-sort and re-fork fzf hundreds
    // of times. Coalesce into a single rebuild.
    Timer {
        id: rebuildTimer
        interval: 250
        repeat: false
        onTriggered: root.rebuild()
    }

    // The launcher's boot work (desktop-entry index build, sqlite usage read,
    // terminal lookup) is deferred to the first panel open. The index stays
    // reactive through onAppsChanged, so an app installed while the shell runs
    // still appears without any extra rescan here.
    property bool _readyStarted: false

    function ensureReady() {
        if (root._readyStarted)
            return;
        root._readyStarted = true;
        root.rebuild();
        root.ensureUsageSchema();
        root.ensureTerminal();
    }

    // The taskbar tooltip's "open in terminal" action also reads
    // `Launcher.terminal` without opening the launcher, so this must resolve
    // after the first frames even if the panel is never opened. Gated on
    // Startup.warm (one small `sh` fork), or started early by ensureReady().
    function ensureTerminal() {
        if (!terminalProc.running)
            terminalProc.running = true;
    }

    Connections {
        target: Startup
        function onWarmChanged() {
            if (Startup.warm)
                root.ensureTerminal();
        }
    }

    // DesktopEntries fills in progressively at boot; only coalesce rebuilds
    // once the launcher has actually been opened. Before that there is no
    // consumer for the index and rebuilding would re-fork fzf during startup.
    onAppsChanged: {
        if (root._readyStarted)
            rebuildTimer.restart();
    }
    onUsageByIdChanged: root.refilter()
}
