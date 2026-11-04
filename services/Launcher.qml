pragma Singleton

import QtQuick
import Quickshell
import qs.services

// Launcher front end.
//
// The application index, the search ranking and the usage cache live in
// qsnative's `desktop` module (qsnative/src/desktop/): this file sends a query
// and renders the rows it gets back, so no `.desktop` parsing, sorting, TSV
// building or `fzf` fork happens in the shell process any more.
//
// One query is in flight at a time — a stalled daemon costs one queued string
// instead of one message per keystroke. Every request carries a monotonic id
// and an answer for anything older than the latest request is dropped.
//
// Launching stays QML policy: `mullvad-exclude` wrapping, the terminal
// fallback, and raising an already-open single-instance app all live here.
Singleton {
    id: root

    // Current ordered rows, best first: {id,name,icon,startupClass,command,
    // workingDirectory,runInTerminal}. Plain data — the daemon's answer is
    // rendered as-is.
    property var results: []
    property string query: ""
    // True while the panel is on screen.
    property bool panelOpen: false
    // One-shot Mullvad bypass, armed by ctrl+enter in the panel and consumed by
    // that launch. Persistent per-app rules live in Settings.mullvadBypass.
    property bool bypassOnce: false
    // True while ctrl is held in the open panel: the rows show the bypass
    // marker then, because ctrl+enter launches outside the tunnel.
    property bool ctrlHeld: false
    property int selectedIndex: 0

    readonly property int count: results.length
    // A query is on the wire; the panel shows "searching…" for that frame.
    readonly property bool filtering: root._inFlight

    // Resolved by the daemon's PATH scan (`desktop.state`). The taskbar
    // tooltip reads it without ever opening the launcher.
    property string terminal: ""

    // ── query pipeline ──
    property bool _inFlight: false
    property int _requestId: 0
    property string _inFlightQuery: ""
    // Latest query typed while a request was running; null = nothing queued.
    property var _pendingQuery: null

    function setQuery(text) {
        if (text === root.query)
            return;
        root.query = text;
        root.selectedIndex = 0;
        root.request();
    }

    function request() {
        if (!Store.ready) {
            // Before the daemon answers (or while it is down) the launcher is
            // still usable: a name filter over Quickshell's own index.
            root.fallback(root.query);
            return;
        }
        if (root._inFlight) {
            root._pendingQuery = root.query;
            return;
        }
        root.send(root.query);
    }

    function send(text) {
        root._inFlight = true;
        root._inFlightQuery = text;
        const id = ++root._requestId;
        watchdog.restart();
        Store.rpc("desktop.query", { request_id: id, query: text, limit: 200 },
                  d => root.received(id, d));
    }

    function received(id, d) {
        watchdog.stop();
        root._inFlight = false;
        // Drop a stale answer, but always drain the queue: the pending query is
        // the newest thing the user typed.
        if (id === root._requestId && d && d.query === root._inFlightQuery
                && Array.isArray(d.rows))
            root.applyRows(d.rows);
        const next = root._pendingQuery;
        root._pendingQuery = null;
        if (next !== null && next !== root._inFlightQuery)
            root.send(next);
    }

    // A reply that never arrives (daemon died mid-query, or an op that answered
    // `{error}` — Store deliberately does not run the callback for those) must
    // not leave the panel stuck on "searching…": one one-shot timer, armed only
    // while a request is outstanding, degrades to the local filter.
    Timer {
        id: watchdog
        interval: 2000
        repeat: false
        onTriggered: {
            root._inFlight = false;
            root._pendingQuery = null;
            root.fallback(root.query);
        }
    }

    function applyRows(rows) {
        root.results = rows;
        if (root.selectedIndex >= rows.length)
            root.selectedIndex = Math.max(0, rows.length - 1);
    }

    function fallback(text) {
        const q = text.trim().toLowerCase();
        const out = [];
        for (const e of DesktopEntries.applications.values) {
            if (!e || !e.id)
                continue;
            const name = e.name || e.id;
            if (q !== "" && name.toLowerCase().indexOf(q) === -1)
                continue;
            out.push({
                id: e.id,
                name: name,
                icon: e.icon || "",
                startupClass: e.startupClass || "",
                command: e.command || [],
                workingDirectory: e.workingDirectory || "",
                runInTerminal: !!e.runInTerminal
            });
        }
        out.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
        root.applyRows(out);
    }

    // ── selection / panel lifecycle ──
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

    // Called by the panel once it has closed: drop the result rows (delegates
    // and icons go with them) and forget a queued query.
    function release() {
        root.results = [];
        root.selectedIndex = 0;
        root.ctrlHeld = false;
        root._pendingQuery = null;
    }

    // Used when the panel opens: empty query (= usage order), first item
    // selected.
    function reset() {
        root.query = "";
        root.selectedIndex = 0;
        root.bypassOnce = false;
        root.ctrlHeld = false;
        root.request();
    }

    // ── boot / usage ──
    // ONE call at Startup.warm: it starts the daemon's first scan in the
    // background and resolves the terminal, so the panel's first open is
    // already ranked and the taskbar tooltip has its terminal.
    property bool _readyStarted: false

    function ensureReady() {
        if (root._readyStarted)
            return;
        root._readyStarted = true;
        Store.rpc("desktop.state", {}, d => {
            root.terminal = (d && d.terminal) || "";
        });
    }

    function recordUsage(id) {
        if (!id)
            return;
        // The daemon counts the launch and updates its ranking cache; the panel
        // is closing, so nothing here needs the new order.
        Store.rpc("desktop.bump", { app_id: id });
    }

    Connections {
        target: Startup
        function onWarmChanged() {
            if (Startup.warm)
                root.ensureReady();
        }
    }

    // ── launching ──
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
    // A rule may have been stored as `Alacritty.desktop`, `alacritty` or the
    // app's name (`Settings.bypassKey` is the one normalizer). Matching the id
    // ONLY is what made rule-based rows show no marker after the launcher moved
    // to the daemon's rows.
    function isBypassed(entry) {
        if (!entry)
            return false;
        const rules = Settings.mullvadBypass;
        if (!rules || rules.length === 0)
            return false;
        const keys = [entry.id, entry.name, entry.startupClass]
            .map(v => Settings.bypassKey(v))
            .filter(k => k !== "");
        for (const rule of rules) {
            if (keys.indexOf(Settings.bypassKey(rule)) !== -1)
                return true;
        }
        return false;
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
        const cmd = target.command || [];
        if (target.runInTerminal && cmd.length > 0) {
            const term = root.terminal || "xterm";
            Quickshell.execDetached({
                command: wrap.concat([term, "-e"]).concat(cmd),
                workingDirectory: target.workingDirectory
            });
        } else if (cmd.length > 0) {
            Quickshell.execDetached({
                command: wrap.concat(cmd),
                workingDirectory: target.workingDirectory
            });
        } else {
            // No argv we could expand: Quickshell's own execute() spawns it
            // (it ignores runInTerminal, which is why the branch above exists).
            const entry = DesktopEntries.byId(target.id);
            if (entry)
                entry.execute();
            else
                console.warn("Launcher: no argv and no desktop entry for " + target.id);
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
}
