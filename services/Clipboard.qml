pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Clipboard history, backed by the `veyra clipboard daemon`. The daemon owns
// the ext_data_control protocol (it watches the selection and re-sets it) and
// the SQLite history, so this singleton only mirrors the list for the UI and
// forwards actions over a Unix socket.
//
// Protocol (one `\n`-delimited line per message):
//   daemon -> client : `item\t<id>\t<ctype>\t<sha1>\t<file>\t<ts>\t<snippet>`
//                      `done`   (end of a list reply)
//                      `sync`   (history changed; client re-requests `list`)
//   client -> daemon : `list` | `copy\t<id>` | `remove\t<id>` | `clear`
Singleton {
    id: root

    readonly property string veyra: Quickshell.shellDir + "/veyra/target/release/veyra"

    // Per-shell instance dir, matching veyra's instance_dir(): every
    // quickshell process (this config or another project's) talks to ITS OWN
    // daemon only.
    readonly property string sockPath: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR") || "/tmp";
        return runtime + "/veyra-" + Quickshell.processId + "/veyra-clipboard.sock";
    }

    // Must match the daemon's cache_dir(): $XDG_CACHE_HOME/quickshell/clipboard.
    // (Not Quickshell.cacheDir — that is a per-shell directory.)
    readonly property string cacheDir: {
        const base = Quickshell.env("XDG_CACHE_HOME")
            || ((Quickshell.env("HOME") || "") + "/.cache");
        return base + "/quickshell/clipboard";
    }

    // Newest first. Each entry: { id, ctype, file, path, ts, snippet }.
    property var entries: []
    property int selectedIndex: 0

    // Panel search text; selection operates on the filtered view, not `entries`.
    property string query: ""

    readonly property var filtered: {
        if (root.query === "")
            return root.entries;
        const q = root.query.toLowerCase();
        return root.entries.filter(e => ((e.snippet || "").toLowerCase().indexOf(q) >= 0)
            || (e.ctype === "image" && "image".indexOf(q) >= 0));
    }

    readonly property int count: filtered.length
    readonly property var selected: {
        if (selectedIndex < 0 || selectedIndex >= filtered.length)
            return null;
        return filtered[selectedIndex];
    }

    function setQuery(text) {
        if (text === root.query)
            return;
        root.query = text;
        root.selectedIndex = 0;
    }

    function reset() {
        root.query = "";
        root.selectedIndex = 0;
    }

    signal historyChanged()

    // Parsed-list accumulator (a `list` reply arrives as many lines + `done`).
    property var pending: []
    property bool loading: false

    function requestList() {
        if (!sock.connected)
            return;
        root.loading = true;
        root.pending = [];
        sock.write("list\n");
        sock.flush();
    }

    function select(i) {
        if (root.filtered.length === 0) {
            root.selectedIndex = 0;
            return;
        }
        root.selectedIndex = Math.max(0, Math.min(root.filtered.length - 1, i));
    }

    function move(delta) {
        root.select(root.selectedIndex + delta);
    }

    function selectFirst() {
        root.select(0);
    }

    // Copy one specific entry (row click), independent of the selection.
    function copyEntry(entry) {
        if (!entry || !sock.connected)
            return;
        sock.write("copy\t" + entry.id + "\n");
        sock.flush();
    }

    function copySelected() {
        root.copyEntry(root.selected);
    }

    function removeSelected() {
        const e = root.selected;
        if (!e || !sock.connected)
            return;
        sock.write("remove\t" + e.id + "\n");
        sock.flush();
        // The daemon answers with `sync`, which re-requests the list.
    }

    function clearAll() {
        if (!sock.connected)
            return;
        sock.write("clear\n");
        sock.flush();
    }

    function handleLine(line) {
        if (line === "sync") {
            root.requestList();
            return;
        }
        if (line === "done") {
            root.entries = root.pending;
            root.loading = false;
            if (root.selectedIndex >= root.filtered.length)
                root.selectedIndex = Math.max(0, root.filtered.length - 1);
            root.historyChanged();
            return;
        }
        if (line.startsWith("item\t")) {
            const f = line.split("\t");
            if (f.length < 7)
                return;
            const file = f[4];
            root.pending = [...root.pending, {
                id: parseInt(f[1], 10),
                ctype: f[2],
                file: file,
                path: root.cacheDir + "/" + file,
                ts: parseInt(f[5], 10),
                snippet: f.slice(6).join("\t")
            }];
        }
    }

    Socket {
        id: sock
        path: root.sockPath
        connected: false

        parser: SplitParser {
            onRead: line => root.handleLine(line)
        }

        onConnectedChanged: {
            if (connected)
                root.requestList();
        }
        onError: retryTimer.restart()
    }

    // The daemon may not be listening yet at shell start; retry until it sticks.
    Timer {
        id: retryTimer
        interval: 1500
        repeat: true
        running: !sock.connected && Startup.daemonReady
        onTriggered: {
            if (!sock.connected)
                sock.connected = true;
        }
    }
}
