pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// dwl tag state (see veyra/src/dwl.rs and dwl's config.h control channel).
//
// dwl has no IPC and no compositor QML module: the compositor mirrors its
// `printstatus()` lines over a datagram socket and accepts `view` commands on
// the same socket. veyra owns that socket and relays the state over the shell
// control socket as `dwl\t<json>`:
//   { "tagCount": 9,
//     "monitors": { "eDP-1": { "occ": 1, "sel": 1, "urg": 0, "selmon": true } } }
// Plain data only — no compositor objects ever reach a binding.
Singleton {
    id: root

    // Per-output tag bitset state. Replaced as a whole on every push so entry
    // bindings re-evaluate.
    property var monitors: ({})
    // dwl's TAGCOUNT (config.h); the snapshot carries it, 9 is the default.
    property int tagCount: 9

    readonly property bool active: Session.isDwl

    // Apply a `dwl` snapshot (push or `dwl.status` reply).
    function applyState(d: var): void {
        if (!d)
            return;
        if (typeof d.tagCount === "number" && d.tagCount > 0)
            root.tagCount = d.tagCount;
        root.monitors = d.monitors ? d.monitors : ({});
    }

    // One-shot catch-up for the window between connecting and veyra's first
    // subscribe round-trip (the connect push is cached only after it).
    function refresh(): void {
        if (!root.active)
            return;
        Store.rpc("dwl.status", {}, d => {
            // A live push already beat the reply: keep the newer state.
            if (!d || Object.keys(root.monitors).length > 0)
                return;
            root.applyState(d);
        });
    }

    // Click handler for the strip: route through the daemon (one `view`
    // datagram), never spawn a process per click.
    function view(output: string, tag: int): void {
        if (!root.active || output === "" || tag < 1)
            return;
        Store.rpc("dwl.view", { output: output, tag: tag }, () => {});
    }

    // Same control socket as Colors/Settings; only `dwl\t` lines are ours.
    Socket {
        id: ctl

        path: {
            const runtime = Quickshell.env("XDG_RUNTIME_DIR") || "/tmp";
            return runtime + "/veyra-" + Quickshell.processId + "/veyra-control.sock";
        }
        connected: false

        parser: SplitParser {
            onRead: line => {
                if (!line.startsWith("dwl\t"))
                    return;
                try {
                    root.applyState(JSON.parse(line.slice(4)));
                } catch (e) {
                    console.warn("Dwl: bad state: " + e);
                }
            }
        }

        onConnectedChanged: {
            if (ctl.connected)
                root.refresh();
        }

        onError: retry.restart()
    }

    // `connected: false` means nothing dials the socket on its own; this timer
    // starts the connection once the daemon answers (same pattern as Colors).
    Timer {
        id: retry
        interval: 1500
        repeat: true
        running: root.active && !ctl.connected && Startup.daemonReady
        onTriggered: {
            if (!ctl.connected)
                ctl.connected = true;
        }
    }
}
