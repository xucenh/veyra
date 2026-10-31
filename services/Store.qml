pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Request/response client for the qsnative store (qsnative/src/store.rs).
//
// ONE socket for every SQLite consumer: each caller sends a named op plus a
// JSON object and gets the JSON result in a callback. Nobody else opens the
// DB files, builds SQL or escapes strings.
//
//   Store.call("profiles.load", {}, d => ...)
//
// Ops are handled in the daemon, so a reply can never be out of order with a
// write issued later on the same connection.
Singleton {
    id: root

    readonly property string controlSock: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR") || "/tmp";
        return runtime + "/qsnative-" + Quickshell.processId + "/qsnative-control.sock";
    }

    readonly property bool ready: sock.connected

    // id -> { line, cb }. Kept until the reply lands so a reconnect can resend
    // instead of silently dropping a write (a connection attempt fails while
    // the daemon is still starting).
    property var _pending: ({})
    property int _nextId: 0

    function call(op, args, cb) {
        const id = ++root._nextId;
        // `store.` is the wire namespace: the daemon only routes prefixed ops
        // here, so a typo can never fall into `settings.set` or another handler.
        const line = "call\t" + id + "\tstore." + op + "\t" + JSON.stringify(args || {}) + "\n";
        const next = Object.assign({}, root._pending);
        next[id] = { line: line, cb: cb };
        root._pending = next;
        if (sock.connected) {
            sock.write(line);
            sock.flush();
        }
    }

    function _settle(line) {
        const parts = line.split("\t");
        const id = parts.length > 1 ? parts[1] : "";
        const text = parts.slice(2).join("\t");
        const entry = root._pending[id];
        if (entry === undefined) {
            console.warn("Store: stray reply " + line);
            return;
        }
        const next = Object.assign({}, root._pending);
        delete next[id];
        root._pending = next;
        let data = null;
        try {
            data = JSON.parse(text);
        } catch (e) {
            console.warn("Store: bad reply: " + e);
            return;
        }
        // A failed op does NOT run the callback: `profiles.load` answering
        // `{}` would look like an empty DB and could trigger a reseed. The op
        // is logged and the caller keeps its previous state.
        if (data && data.error !== undefined) {
            console.warn("Store: " + data.error);
            return;
        }
        if (entry.cb)
            entry.cb(data === null ? {} : data);
    }

    function _flushPending() {
        for (const id in root._pending) {
            sock.write(root._pending[id].line);
        }
        sock.flush();
    }

    Socket {
        id: sock
        path: root.controlSock
        connected: false

        parser: SplitParser {
            onRead: line => {
                if (line.startsWith("ret\t"))
                    root._settle(line);
                else if (line.startsWith("err\t"))
                    console.warn("Store: " + line.slice(4));
            }
        }

        onConnectedChanged: {
            if (sock.connected)
                root._flushPending();
        }

        onError: retry.restart()
    }

    // The daemon starts at Startup.warm; retry until the connection sticks.
    // Faster than the clipboard/nightlight 1.5 s: `Displays` boot reads the DB
    // through here, and that apply should not wait longer than it must.
    Timer {
        id: retry
        interval: 250
        repeat: true
        running: !sock.connected && Startup.daemonReady
        onTriggered: {
            if (!sock.connected)
                sock.connected = true;
        }
    }
}
