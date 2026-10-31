pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string dir: {
        const home = Quickshell.env("HOME") || "";
        return home + "/Pictures/Wallpaper";
    }
    readonly property string cacheDir: {
        const home = Quickshell.env("HOME") || "";
        return home + "/.cache/quickshell-wallpapers";
    }

    property var wallpapers: []
    property int selectedIndex: 0
    property string current: ""
    property bool scanning: false

    readonly property int count: wallpapers.length

    function scan() {
        root.scanning = true;
        scanProc.running = true;
    }

    // Drop the list (and its thumb paths) while the picker is closed. `current`
    // stays: the background and the restore depend on it. A reopen rescans and
    // re-selects `current` via indexOfPath.
    function release() {
        scanProc.running = false;
        scanProc.pending = [];
        root.scanning = false;
        root.wallpapers = [];
        root.selectedIndex = 0;
    }

    function fileUrl(path) {
        if (!path)
            return "";
        return "file://" + path.replace(/ /g, "%20")
            .replace(/\(/g, "%28").replace(/\)/g, "%29")
            .replace(/'/g, "%27").replace(/#/g, "%23");
    }

    function indexOfPath(path) {
        if (!path)
            return -1;
        for (let i = 0; i < wallpapers.length; i++) {
            if (wallpapers[i].orig === path)
                return i;
        }
        return -1;
    }

    function apply(path) {
        if (!path)
            return;
        root.current = path;
        // --source-color-index 0 skips matugen's interactive color picker
        // (would hang a detached process waiting for arrow-key input).
        // --continue-on-error keeps going when post_hooks fail (e.g. tmux
        // hook with no tmux server).
        matugenProc.command = ["matugen", "image", path,
            "--source-color-index", "0", "--continue-on-error"];
        matugenProc.startDetached();
        root.persist(path);
        // Publish a world-readable copy for the greetd greeter (runs as user
        // `greeter`, no root involved): /tmp is sticky + world-readable, and
        // `install -m644` guarantees the greeter can read it. The greeter
        // falls back to wallpaper.state when this is missing (fresh boot).
        root.publishGreeter(path);
    }

    // Copy the wallpaper where the greeter reads it:
    // /etc/greetd/quickshell/ is user-owned, so `install` works with no
    // root. Extensionless on purpose: Qt sniffs the format, so png/jpg/webp
    // all work with one fixed Image source (relative `source: "wallpaper"`,
    // so the repo clone and the /etc copy need zero edits).
    function publishGreeter(path) {
        if (!path)
            return;
        greeterWrite.command = ["install", "-m644", path, "/tmp/qs-greeter-wallpaper"];
        greeterWrite.startDetached();
        greeterEtc.command = ["install", "-m644", path, "/etc/greetd/quickshell/wallpaper"];
        greeterEtc.startDetached();
    }

    readonly property string qsnative: Quickshell.shellDir + "/qsnative/target/release/qsnative"

    // Daemon control socket (qsnative/src/control.rs): the state file is one
    // `write()` on the connection the shell already has, not a process fork.
    readonly property string controlSock: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR") || "/tmp";
        return runtime + "/qsnative-" + Quickshell.processId + "/qsnative-control.sock";
    }

    function persist(path) {
        if (ctl.connected) {
            ctl.write("wallpaper.set\t" + path + "\n");
            ctl.flush();
            return;
        }
        // Dead daemon (the shell does not revive it — see AGENTS.md): fall back
        // to the one-shot CLI so a crash never loses the saved wallpaper.
        stateWrite.command = [qsnative, "wallpaper", "set", path];
        stateWrite.startDetached();
    }

    Socket {
        id: ctl
        path: root.controlSock
        connected: false

        parser: SplitParser {
            onRead: line => {
                if (line.startsWith("err\t"))
                    console.warn("Wallpapers: control: " + line.slice(4));
            }
        }

        onError: ctlRetry.restart()
    }

    // The daemon starts at Startup.warm; retry until the connection sticks.
    Timer {
        id: ctlRetry
        interval: 1500
        repeat: true
        running: !ctl.connected && Startup.daemonReady
        onTriggered: {
            if (!ctl.connected)
                ctl.connected = true;
        }
    }

    Process {
        id: scanProc
        running: false
        command: ["sh", "-c",
            'CACHE="' + root.cacheDir + '"; WALL="' + root.dir + '"; ' +
            'mkdir -p "$CACHE"; ' +
            'for f in "$WALL"/*; do ' +
            '[ -f "$f" ] || continue; ' +
            'case "${f##*.}" in ' +
            'jpg|jpeg|png|webp|bmp|JPG|JPEG|PNG|WEBP|BMP) ;; ' +
            '*) continue ;; ' +
            'esac; ' +
            'key=$(printf "%s|%s" "$f" "$(stat -c %Y "$f")" | sha1sum | cut -d" " -f1); ' +
            'out="$CACHE/$key.webp"; ' +
            '[ -s "$out" ] || magick "$f" -strip -thumbnail "480x270^" ' +
            '-gravity center -extent 480x270 -quality 80 "$out" 2>/dev/null; ' +
            '[ -s "$out" ] || out="$f"; ' +
            'printf "%s|%s\\n" "$out" "$f"; ' +
            'done'
        ]

        property var pending: []

        stdout: SplitParser {
            onRead: line => {
                const t = line.trim();
                if (t === "")
                    return;
                const sep = t.indexOf("|");
                if (sep < 0)
                    return;
                scanProc.pending.push({
                    thumb: t.slice(0, sep),
                    orig: t.slice(sep + 1),
                    name: t.slice(sep + 1).split("/").pop()
                });
            }
        }

        onExited: {
            root.wallpapers = scanProc.pending.sort((a, b) => a.name.localeCompare(b.name));
            scanProc.pending = [];
            const idx = root.indexOfPath(root.current);
            root.selectedIndex = idx >= 0 ? idx : 0;
            root.scanning = false;
        }
    }

    // Restore the saved path in-process (FileView, no qsnative fork): this is
    // on the first-frame path, and the wallpaper background binds to it.
    FileView {
        id: stateView
        path: (Quickshell.env("HOME") || "") + "/.config/quickshell/wallpaper.state"
        onLoaded: {
            const p = this.text().trim();
            if (p !== "") {
                root.current = p;
                // Republish: /tmp is wiped on reboot, so the copy the
                // greeter reads may be gone while the state survived.
                republishTimer.restart();
            }
        }
    }

    // The greeter copy is republished AFTER the first frames: it is two
    // detached `install` forks plus a file copy, and nothing needs it while
    // this shell is running (the greeter only runs before/after the session).
    Timer {
        id: republishTimer
        interval: 3000
        onTriggered: {
            if (root.current !== "")
                root.publishGreeter(root.current);
        }
    }

    Process {
        id: matugenProc
        command: ["true"]
        running: false
    }

    // Only a disconnected control socket uses this (see persist).
    Process {
        id: stateWrite
        command: ["true"]
        running: false
    }

    Process {
        id: greeterWrite
        command: ["true"]
        running: false
    }

    Process {
        id: greeterEtc
        command: ["true"]
        running: false
    }
}
