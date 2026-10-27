pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import qs.services
import qs.components.Notifications

// The notification daemon. Owns the NotificationServer, the tracked record
// list, the toast queue, and SQLite persistence (via the sqlite3 CLI so the DB
// lives at an explicit path we control).
//
// Semantics:
//   - close toast  -> hide toast only, record stays in the panel + DB
//   - remove record -> dismiss() the live notification + DELETE its DB row
//   - clear all     -> DELETE every row + empty the list
//   - opening the panel suppresses (drops forever) every toast currently queued
//     or visible; records stay in the panel; new arrivals still toast
//   - the app closing a notification (e.g. you read the message elsewhere) or it
//     expiring removes the record from the panel AND the DB too
Singleton {
    id: root

    property var entries: []
    property var queue: []
    property var writeQueue: []

    // Do Not Disturb: new notifications are recorded but never toast.
    property bool doNotDisturb: false

    readonly property string iconDir: Quickshell.shellDir + "/icons/notifications"
    readonly property string stateIcon: doNotDisturb ? iconDir + "/notifications-off.svg" : iconDir + "/notifications.svg"

    // Toast geometry, shared so the card and its host can never drift apart.
    // Cards are content-sized (cardHeight lives on the entry); these are the
    // host's spacing / capacity.
    readonly property int toastGap: 10
    readonly property int maxToasts: 3

    // Mutating `e.seen` inside `entries` does not notify bindings; bump this.
    property int revision: 0
    property int uidCounter: 0

    readonly property int count: entries.length
    readonly property int unread: {
        revision;
        return entries.filter(e => !e.seen).length;
    }

    // Every toast in the model (waiting to be shown or already on screen).
    readonly property var toastModel: queue
    // The subset that actually occupies screen space, newest first.
    readonly property var shownToast: queue.filter(
        e => e.toastState === "visible" || e.toastState === "hiding")

    NotificationServer {
        id: server

        actionsSupported: true
        actionIconsSupported: true
        bodySupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        bodyImagesSupported: true
        imageSupported: true
        inlineReplySupported: true
        persistenceSupported: true

        // The DB is our history; do not re-emit old notifications on reload.
        keepOnReload: false

        onNotification: notification => root.receive(notification)
    }

    function nextUid() {
        root.uidCounter = root.uidCounter + 1;
        return root.uidCounter;
    }

    // A notification we refuse to show must not be left tracked: with
    // `tracked = false` the server closes it itself as soon as the handler
    // returns (freedesktop: CloseNotification = "handled, drop it").
    function reject(notification) {
        try { notification.tracked = false; } catch (e) {}
    }

    // ── Duplicate burst guard ──
    // Chat/launcher apps re-send the same content several times in a row
    // (Steam, Telegram, build watchers). Identical app+summary+body inside
    // `dedupBurstMs` bumps the existing card instead of stacking duplicates.
    readonly property int dedupBurstMs: 4000
    property var recentKeys: []

    function dedupeKey(o) {
        if (!o)
            return "";
        const clean = t => String(t === undefined || t === null ? "" : t)
            .replace(/<[^>]*>/g, "").replace(/\s+/g, " ").trim().toLowerCase();
        const app = clean(o.desktop || o.desktopEntry || o.app || o.appName);
        const summary = clean(o.summary);
        const body = clean(o.body);
        if (app === "" && summary === "" && body === "")
            return "";
        return app + "\u0000" + summary + "\u0000" + body;
    }

    function pruneKeys() {
        const cutoff = Date.now() - root.dedupBurstMs;
        root.recentKeys = root.recentKeys.filter(k => k && k.at >= cutoff);
    }

    function findDuplicate(key) {
        root.pruneKeys();
        if (key === "" || !root.recentKeys.some(k => k.key === key))
            return null;
        return root.entries.find(e => !e.removing && root.dedupeKey(e) === key) || null;
    }

    // Re-sent / repeated content: promote the card to the top of the list and
    // restart its toast countdown (unless the pointer is on it).
    function bump(entry) {
        if (!entry || entry.removing)
            return;
        if (root.entries.indexOf(entry) !== -1 && root.entries[0] !== entry) {
            root.entries = [entry, ...root.entries.filter(e => e !== entry)];
            root.revision++;
        }
        if (entry.toastState === "visible" && !entry.hovered)
            entry.beginCountdown();
    }

    function receive(notification) {
        if (!notification.appName && !notification.summary
                && !notification.body && !notification.image) {
            root.reject(notification);
            return;
        }

        notification.tracked = true;

        const idStr = String(notification.id === undefined || notification.id === null
                             ? "" : notification.id);
        const appStr = notification.appName || "";

        if (idStr !== "") {
            const existing = root.entries.find(
                e => e.nid === idStr && e.app === appStr && !e.removing);
            if (existing) {
                // Same (app, id) re-sent: update in place (progress, edits) and
                // revive it if the app had closed it. A restored row becomes a
                // live one again, so its future edits reach the DB.
                existing.closed = false;
                existing.restored = false;
                existing.notification = notification;
                existing.syncFields();
                root.bump(existing);
                return;
            }
        }

        const key = root.dedupeKey(notification);
        const dup = root.findDuplicate(key);
        if (dup) {
            root.bump(dup);
            root.reject(notification);
            return;
        }
        if (key !== "") {
            root.pruneKeys();
            root.recentKeys = [...root.recentKeys, { key: key, at: Date.now() }];
        }

        const entry = entryComponent.createObject(root, {
            uid: root.nextUid(),
            notification: notification,
            restored: false
        });

        // Transient = "never remember me": toast only, no panel row, no DB. The
        // entry is owned by `ephemeral` until its toast is gone.
        if (entry.isTransient) {
            root.ephemeral = [entry, ...root.ephemeral];
            if (!root.doNotDisturb || entry.isCritical)
                root.enqueue(entry);
            return;
        }

        root.entries = [entry, ...root.entries];
        root.revision++;
        if (root.entries.length > 100) {
            // Trimmed history: destroy the records instead of leaking them.
            // `removing` makes their close() handler a no-op first.
            const drop = root.entries.slice(100);
            root.entries = root.entries.slice(0, 100);
            for (const e of drop)
                e.removing = true;
            Qt.callLater(() => {
                for (const e of drop) {
                    try { e.destroy(); } catch (err) {}
                }
            });
        }

        // New arrivals always toast, even right after the panel was opened:
        // suppression only drops the toasts that were queued/visible at that
        // moment (queue was emptied), it is not sticky. Critical bypasses Do
        // Not Disturb (a low battery / failing disk must still be seen).
        if (!root.doNotDisturb || entry.isCritical)
            root.enqueue(entry);
    }

    Component {
        id: entryComponent
        NotificationEntry {}
    }

    // ── Toast queue ──
    // Newest first: the queue order is also the display order (top to bottom),
    // so a new toast appears on top and the rest slide down.
    readonly property int maxQueue: 12

    // Transient entries live outside `entries` (they are not history), so they
    // need an owner: released once their toast is gone.
    property var ephemeral: []

    function releaseEphemeral(entry) {
        entry.removing = true;   // makes a late close() a no-op
        root.ephemeral = root.ephemeral.filter(e => e !== entry);
        try { if (entry.notification) entry.notification.dismiss(); } catch (e) {}
        Qt.callLater(() => { try { entry.destroy(); } catch (e) {} });
    }

    function enqueue(entry) {
        if (root.queue.indexOf(entry) !== -1)
            return;

        // A burst of notifications must not grow the waiting queue without
        // bound: the OLDEST waiting toast is dropped (its record stays in the
        // panel). Visible toasts are never cut this way.
        const waiting = root.queue.filter(e => e.toastState === "waiting");
        if (waiting.length >= root.maxQueue) {
            const victim = waiting[waiting.length - 1];
            victim.toastState = "gone";
            root.queue = root.queue.filter(e => e !== victim);
            // Transients are not in `entries`, so nothing else owns them.
            if (root.entries.indexOf(victim) === -1)
                root.releaseEphemeral(victim);
        }

        root.queue = [entry, ...root.queue];
        root.fill();
    }

    function dequeue(entry) {
        root.queue = root.queue.filter(e => e !== entry);
        root.fill();
    }

    // A live notification was closed. The close reason is what decides whether
    // the record survives:
    //   - CloseRequested (the app closed it, e.g. read elsewhere) -> remove
    //   - Expired                                                 -> remove
    //   - Dismissed (the user acted; already removed)             -> hide only
    // Everything also drops its toast.
    function close(entry, reason) {
        if (!entry || entry.removing)
            return;
        entry.counting = false;
        if (entry.toastState === "visible") {
            entry.toastState = "hiding";   // animates out, hideTimer removes it
        } else if (entry.toastState !== "hiding") {
            entry.toastState = "gone";
            root.dequeue(entry);
        }

        if (reason === NotificationCloseReason.CloseRequested
                || reason === NotificationCloseReason.Expired) {
            Notifications.remove(entry);
        }
    }

    // Hide the toast only: the record stays in the panel and the DB.
    function dismissToast(entry) {
        root.hideToast(entry);
    }

    // Quick hide (fade + slide out) followed by a real removal once the
    // animation is done. Used by the close button, by expiry, and by eviction.
    function hideToast(entry) {
        if (!entry || entry.toastState !== "visible")
            return;
        entry.counting = false;
        entry.toastState = "hiding";
    }

    // Queue order == display order (newest first). Frees slots for the waiting
    // entries: if everything is taken, the OLDEST on-screen toast is hidden
    // right away instead of making the new one wait for an expiry.
    function fill() {
        for (let guard = 0; guard < 8; guard++) {
            const waiting = root.queue.some(e => e.toastState === "waiting" && !e.closed);
            if (!waiting)
                return;

            const visible = root.queue.filter(e => e.toastState === "visible");
            if (visible.length >= root.maxToasts) {
                // Evict the oldest toast nobody is pointing at, so hovering a
                // card keeps it on screen instead of losing it to the newcomer.
                const idle = visible.filter(e => !e.hovered);
                const pool = idle.length > 0 ? idle : visible;
                const oldest = pool[pool.length - 1];
                if (!oldest)
                    return;
                root.hideToast(oldest);
                continue;
            }

            const next = root.queue.find(e => e.toastState === "waiting" && !e.closed);
            if (!next)
                return;
            next.toastState = "visible";
            next.beginCountdown();
        }
    }

    function toastExpired(entry) {
        root.hideToast(entry);
    }

    // Called by the entry once its hide animation finished.
    function finishHide(entry) {
        if (!entry || entry.removing || entry.toastState !== "hiding")
            return;
        entry.toastState = "gone";
        root.dequeue(entry);
        // Transient toasts have no record in `entries`: nothing else would
        // ever destroy them.
        if (root.entries.indexOf(entry) === -1)
            root.releaseEphemeral(entry);
    }

    // Hide + forget every toast currently showing/queued (panel opened).
    function suppressToasts() {
        const dropped = root.queue.filter(e => root.entries.indexOf(e) === -1);
        for (const e of root.queue) {
            e.counting = false;
            e.toastState = "gone";
        }
        root.queue = [];
        for (const e of dropped)
            root.releaseEphemeral(e);
    }

    function markSeen() {
        for (const e of root.entries)
            e.seen = true;
        root.revision++;
    }

    function remove(entry) {
        if (!entry || entry.removing)
            return;
        entry.removing = true;

        // Pull the values we need BEFORE touching anything: once the entry is
        // destroyed every read on it is a use-after-free.
        const app = entry.app;
        const nid = entry.nid;
        const live = entry.notification;

        root.entries = root.entries.filter(e => e !== entry);
        root.ephemeral = root.ephemeral.filter(e => e !== entry);
        root.revision++;
        root.dequeue(entry);
        dbDelete(app, nid);

        // dismiss() re-emits closed(), whose handler calls close() again; the
        // `removing` flag makes that re-entry a no-op. Do it last so nothing
        // above can see a half-released entry.
        try {
            if (live && !entry.closed)
                live.dismiss();
        } catch (e) {}

        // Deferred: destroying an object whose bindings are still being
        // evaluated (panel delegate, toast slot) crashes the JS engine.
        Qt.callLater(() => {
            try { entry.destroy(); } catch (e) {}
        });
    }

    function clearAll() {
        // Empty the models first so views never touch a destroyed object.
        const old = root.entries;
        const ghosts = root.ephemeral;
        root.entries = [];
        root.queue = [];
        root.ephemeral = [];
        root.revision++;

        const live = [];
        for (const e of old) {
            e.removing = true;   // blocks any queued remove() for this record
            if (e.notification)
                live.push(e.notification);
        }
        for (const e of ghosts) {
            e.removing = true;
            if (e.notification)
                live.push(e.notification);
        }

        dbClear();

        Qt.callLater(() => {
            for (const e of old) {
                try { e.destroy(); } catch (err) {}
            }
            for (const e of ghosts) {
                try { e.destroy(); } catch (err) {}
            }
        });

        for (const n of live) {
            try { n.dismiss(); } catch (err) {}
        }
    }

    // ── SQLite (sqlite3 CLI; DB at an explicit path) ──
    readonly property string dbPath: {
        const home = Quickshell.env("HOME") || "";
        return home + "/.config/quickshell/notifications.db";
    }

    function sqlQuote(value) {
        const s = value === undefined || value === null ? "" : String(value);
        return "'" + s.replace(/'/g, "''") + "'";
    }

    // Only durable images are worth persisting. `image://qsimage/N` and other
    // provider URLs are transient (the client's data is gone after the
    // notification, and the DB is read back in a fresh process), so restored
    // rows would show a blank box. Drop them on write.
    function persistableImage(image) {
        const s = image || "";
        if (s === "" || s.startsWith("image://qsimage/"))
            return "";
        return s;
    }

    function schemaSql() {
        return "CREATE TABLE IF NOT EXISTS notifications ("
             + "id INTEGER PRIMARY KEY AUTOINCREMENT,"
             + "nid TEXT NOT NULL DEFAULT '',"
             + "app TEXT NOT NULL DEFAULT '',"
             + "app_icon TEXT NOT NULL DEFAULT '',"
             + "summary TEXT NOT NULL DEFAULT '',"
             + "body TEXT NOT NULL DEFAULT '',"
             + "urgency INTEGER NOT NULL DEFAULT 1,"
             + "desktop TEXT NOT NULL DEFAULT '',"
             + "image TEXT NOT NULL DEFAULT '',"
             + "actions TEXT NOT NULL DEFAULT '[]',"
             + "ts INTEGER NOT NULL DEFAULT 0,"
             + "UNIQUE(app, nid));";
    }

    // ── Deferred history bootstrap ──
    // One sqlite3 fork for BOTH the schema and the history read (was two),
    // started after the first frames (Startup.warm) or immediately when the
    // notification panel is opened. The NotificationServer itself still
    // registers at boot — only the history/database work is delayed, so
    // incoming notifications are received (and queued for persistence) as
    // before.
    property bool dbReady: false
    property bool _dbStarted: false

    function ensureLoaded() {
        if (root._dbStarted)
            return;
        root._dbStarted = true;
        loadProc.command = ["sqlite3", "-json", root.dbPath,
            root.schemaSql()
            + "SELECT nid,app,app_icon,summary,body,urgency,desktop,image,actions,ts "
            + "FROM notifications ORDER BY id DESC;"];
        loadProc.running = true;
    }

    Connections {
        target: Startup
        function onWarmChanged() {
            if (Startup.warm)
                root.ensureLoaded();
        }
    }

    // Writes are serialized: starting a Process that is already running would
    // silently drop the command, so queue the SQL and pump one at a time.
    function queueWrite(sql) {
        root.writeQueue = [...root.writeQueue, sql];
        pumpWrite();
    }

    function pumpWrite() {
        // The table is created by the deferred bootstrap below; every write
        // that arrived before it stays queued and is flushed right after.
        if (!root.dbReady || root.writeQueue.length === 0 || writeProc.running)
            return;
        writeProc.command = ["sqlite3", root.dbPath, root.writeQueue[0]];
        writeProc.running = true;
    }

    function persist(entry) {
        if (!entry || entry.restored || entry.closed || entry.isTransient)
            return;
        if (entry.nid === "")
            return;
        let actionsJson = "[]";
        try { actionsJson = JSON.stringify(entry.actions); } catch (e) {}

        const sql = "INSERT INTO notifications "
            + "(nid,app,app_icon,summary,body,urgency,desktop,image,actions,ts) VALUES ("
            + [root.sqlQuote(entry.nid), root.sqlQuote(entry.app),
               root.sqlQuote(entry.appIcon), root.sqlQuote(entry.summary),
               root.sqlQuote(entry.body), Math.max(0, entry.urgency | 0),
               root.sqlQuote(entry.desktop), root.sqlQuote(root.persistableImage(entry.image)),
               root.sqlQuote(actionsJson), Math.round(entry.time)].join(",")
            + ") ON CONFLICT(app,nid) DO UPDATE SET "
            + "app_icon=excluded.app_icon,summary=excluded.summary,body=excluded.body,"
            + "urgency=excluded.urgency,desktop=excluded.desktop,image=excluded.image,"
            + "actions=excluded.actions,ts=excluded.ts;";

        root.queueWrite(sql);
    }

    function dbDelete(app, nid) {
        if (nid === "")
            return;
        root.queueWrite("DELETE FROM notifications WHERE nid="
            + root.sqlQuote(nid) + " AND app=" + root.sqlQuote(app) + ";");
    }

    function dbClear() {
        root.queueWrite("DELETE FROM notifications;");
    }

    Process {
        id: loadProc
        running: false
        command: ["true"]
        stdout: StdioCollector {
            onStreamFinished: {
                let rows = [];
                try { rows = JSON.parse(this.text.trim() || "[]"); } catch (e) { rows = []; }

                // Merge: a live notification that arrived while the schema/load
                // ran already pushed an entry, so never clobber live state.
                const have = new Set(root.entries.map(e => e.app + "\u0000" + e.nid));
                const restored = [];
                for (const row of rows.slice(0, 100)) {
                    const nid = String(row.nid === undefined || row.nid === null ? "" : row.nid);
                    const app = row.app || "";
                    if (nid !== "" && have.has(app + "\u0000" + nid))
                        continue;
                    let actions = [];
                    try { actions = JSON.parse(row.actions || "[]"); } catch (e) {}
                    restored.push(entryComponent.createObject(root, {
                        uid: root.nextUid(),
                        restored: true,
                        toastState: "gone",
                        nid: nid,
                        app: app,
                        appIcon: row.app_icon || "",
                        summary: row.summary || "",
                        body: row.body || "",
                        image: root.persistableImage(row.image || ""),
                        desktop: row.desktop || "",
                        urgency: typeof row.urgency === "number" ? row.urgency : 1,
                        actions: actions,
                        time: typeof row.ts === "number" ? row.ts : Date.now(),
                        seen: true
                    }));
                }
                if (restored.length > 0) {
                    root.entries = [...restored, ...root.entries];
                    root.revision++;
                }
                // Schema exists now: let anything queued during startup run.
                root.dbReady = true;
                // The DB used to grow forever (only the in-memory list was
                // capped at 100): keep the newest 100 rows and drop the rest.
                // Gated on the row count so a normal boot pays no extra fork.
                if (rows.length > 100) {
                    root.queueWrite("DELETE FROM notifications WHERE id NOT IN "
                        + "(SELECT id FROM notifications ORDER BY id DESC LIMIT 100);");
                }
                root.pumpWrite();
            }
        }
    }

    Process {
        id: writeProc
        running: false
        command: ["true"]
        onExited: {
            if (root.writeQueue.length > 0)
                root.writeQueue = root.writeQueue.slice(1);
            root.pumpWrite();
        }
    }

    // The database bootstrap is deferred (see ensureLoaded): history is not
    // needed for the first frame, and the notification server is live either
    // way. Startup.warm flips it; opening the panel can also trigger it early.
}