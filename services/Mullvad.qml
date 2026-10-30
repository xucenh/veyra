pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Mullvad VPN through the `mullvad` CLI. The daemon owns every bit of state
// (settings, relay constraints, tunnel), so nothing is persisted here: each
// value is read back from the CLI, and a setting is applied by running the
// same command the app would.
//
// Forks are gated: nothing runs at boot, the probe + first read happen on the
// first network-panel open, and status polling only ticks while `active`
// (the network panel is open). `mullvad relay list` is one fork (~700 lines)
// and is cached for the shell's lifetime; the refresh button re-reads it after
// `mullvad relay update`.
Singleton {
    id: root

    // ── availability ──
    property bool checked: false
    property bool available: false

    // ── tunnel state (from `mullvad status`) ──
    property string state: "unknown"
    property string relay: ""
    property string visibleLocation: ""

    readonly property bool connected: root.state === "connected"
    readonly property bool busy: root.state === "connecting"
        || root.state === "disconnecting"
    readonly property bool up: root.connected || root.busy

    readonly property string stateLabel: {
        switch (root.state) {
        case "connected": return "connected";
        case "connecting": return "connecting\u2026";
        case "disconnecting": return "disconnecting\u2026";
        case "disconnected": return "disconnected";
        case "blocked": return "blocked";
        case "error": return "error";
        }
        return "unavailable";
    }

    // ── settings (from `mullvad relay get` / `anti-censorship get`) ──
    property string country: ""     // two-letter code, "" = any location
    property string city: ""        // three-letter code
    property string host: ""        // relay hostname
    property string mode: ""        // anti-censorship mode

    readonly property var modeOptions: ["auto", "off", "wireguard-port",
        "udp2tcp", "shadowsocks", "quic", "lwo"]

    // ── split tunneling ──
    // Two ways in, both per-PID and volatile (the daemon keeps only the PIDs):
    // `mullvad-exclude CMD` at launch (the launcher wraps its Exec) and
    // `mullvad split-tunnel add <pid>` for an ALREADY running process (the
    // taskbar menu). `daemonUp` is separate from `available` (binary present)
    // and gates every Mullvad surface.
    property bool daemonUp: false
    property var excluded: []       // [{ pid, name }]
    property string notice: ""      // one-line result of the last bypass action
    property bool picking: false    // `niri msg pick-window` is waiting for a click

    // ── relay tree (from `mullvad relay list`) ──
    property var relays: []         // [{ code, name, cities: [{ code, name, hosts: [] }] }]
    property bool relaysLoaded: false
    property bool relaysBusy: false
    property string error: ""

    // ── per-relay protocol support (from the daemon's relay cache) ──
    // `mullvad relay list` prints no feature info, but the daemon's cached
    // relay list does: /var/cache/mullvad-vpn/relays.json (world-readable,
    // rewritten by `mullvad relay update`). features.<method> is null when the
    // relay does not support it, an object when it does; Shadowsocks support
    // is the presence of shadowsocks_extra_addr_in.
    property var lwoHosts: ({})
    property var quicHosts: ({})
    property var ssHosts: ({})
    property bool featuresLoaded: false

    // Modes that only SOME relays support. udp2tcp / wireguard-port are
    // port-level (every relay), auto/off impose nothing, DAITA is a tunnel
    // option, not an anti-censorship mode.
    readonly property string modeFeature: root.mode === "lwo"
        || root.mode === "quic" || root.mode === "shadowsocks" ? root.mode : ""

    function supports(host) {
        if (root.modeFeature === "" || !root.featuresLoaded)
            return true;
        const map = root.modeFeature === "lwo" ? root.lwoHosts
            : root.modeFeature === "quic" ? root.quicHosts : root.ssHosts;
        return map[host] === true;
    }

    // Tree the UI shows: relays whose hostname does not support the selected
    // protocol are dropped, then empty cities/countries. Nothing is filtered
    // until the feature cache is parsed, so the tree is never empty because of
    // a slow read.
    readonly property var filteredRelays: {
        if (!root.featuresLoaded || root.modeFeature === "")
            return root.relays;
        const out = [];
        for (const c of root.relays) {
            const cities = [];
            for (const ct of c.cities) {
                const hosts = ct.hosts.filter(h => root.supports(h));
                if (hosts.length)
                    cities.push({ code: ct.code, name: ct.name, hosts: hosts });
            }
            if (cities.length)
                out.push({ code: c.code, name: c.name, cities: cities });
        }
        return out;
    }

    readonly property string locationLabel: {
        if (root.country === "")
            return root.host !== "" ? root.host : "any location";
        let out = root.countryName(root.country);
        if (root.city !== "")
            out += ", " + root.cityName(root.country, root.city);
        if (root.host !== "")
            out += " \u00b7 " + root.host;
        return out;
    }

    // Page open => poll. Closed => no forks at all.
    property bool active: false
    onActiveChanged: {
        if (!root.active)
            return;
        root.ensureReady();
        root.refresh();
    }

    function countryName(code) {
        for (const c of root.relays)
            if (c.code === code)
                return c.name;
        return code.toUpperCase();
    }

    function cityName(cc, ci) {
        for (const c of root.relays)
            if (c.code === cc)
                for (const ct of c.cities)
                    if (ct.code === ci)
                        return ct.name;
        return ci;
    }

    function ensureReady() {
        if (root.checked || probe.running)
            return;
        probe.running = true;
    }

    // ── reading ──
    function refresh() {
        // A surface that opens before the warm probe still gets fresh state:
        // the probe's onExited re-runs all reads.
        if (!root.checked) {
            root.ensureReady();
            return;
        }
        if (!root.available || statusProc.running)
            return;
        statusProc.running = true;
    }

    // ── split tunneling ──
    function refreshExcluded() {
        if (!root.available || excludedProc.running)
            return;
        excludedProc.running = true;
    }

    function splitAction(args) {
        if (!root.available)
            return;
        root.notice = "";
        splitProc.command = ["mullvad", "split-tunnel"].concat(args);
        splitProc.running = true;
    }

    // Exclude every process of one window. The pid always comes from the
    // taskbar row (niri's window model, Hyprland's raw client JSON); name
    // matching is NOT an option: `comm` is rarely the app id, which is why
    // `pgrep` found nothing for most apps.
    function excludePid(pid) {
        const p = Number(pid) || 0;
        if (p <= 0 || !root.available)
            return;
        root.splitAction(["add", String(p)]);
    }

    // `niri msg pick-window` blocks until a window is clicked, then prints its
    // PID — the exact one. Cancelling (Esc) prints nothing.
    function pickWindow() {
        if (!root.available || pickProc.running)
            return;
        root.notice = "";
        root.picking = true;
        pickProc.running = true;
    }

    function unexcludePid(pid) {
        root.splitAction(["delete", String(pid)]);
    }

    // `excluded` is the daemon's live list (refreshed on every surface open), so
    // a pid is either bypassing or not — the bypass affordances are TOGGLES, not
    // "add" only. Compares as strings: the list holds the CLI's text output.
    function isExcluded(pid) {
        const p = String(Number(pid) || 0);
        for (const e of root.excluded) {
            if (String(e.pid) === p)
                return true;
        }
        return false;
    }

    function togglePid(pid) {
        const p = Number(pid) || 0;
        if (p <= 0)
            return;
        if (root.isExcluded(p))
            root.unexcludePid(p);
        else
            root.excludePid(p);
    }

    function clearExcluded() {
        root.splitAction(["clear"]);
    }

    // Settings change rarely, so they are read on open + after a write, never
    // on the status poll.
    function readSettings() {
        if (!root.available)
            return;
        if (!relayGetProc.running)
            relayGetProc.running = true;
        if (!modeGetProc.running)
            modeGetProc.running = true;
    }

    function loadRelays(update) {
        if (!root.available)
            return;
        const proc = update ? relayUpdateProc : relayListProc;
        if (proc.running || relayUpdateProc.running || relayListProc.running)
            return;
        root.relaysBusy = true;
        proc.running = true;
    }

    // ── writing ──
    function connect() {
        if (!root.available || root.up)
            return;
        root.error = "";
        root.state = "connecting";
        action(["connect"]);
    }

    function disconnect() {
        if (!root.available || root.state === "disconnected")
            return;
        root.error = "";
        root.state = "disconnecting";
        action(["disconnect"]);
    }

    function toggle() {
        if (root.up)
            root.disconnect();
        else
            root.connect();
    }

    // country only, country+city, or country+city+hostname; "" = any.
    function setLocation(cc, ci, host) {
        if (!root.available)
            return;
        root.error = "";
        const args = ["relay", "set", "location"];
        if (cc === "") {
            args.push("any");
        } else {
            args.push(cc);
            if (ci !== "")
                args.push(ci);
            if (host !== "")
                args.push(host);
        }
        root.country = cc;
        root.city = ci;
        root.host = host;
        settingProc.command = ["mullvad"].concat(args);
        settingProc.running = true;
    }

    function setMode(m) {
        if (!root.available || m === "")
            return;
        root.error = "";
        root.mode = m;
        settingProc.command = ["mullvad", "anti-censorship", "set", "mode", m];
        settingProc.running = true;
    }

    function action(args) {
        if (actionProc.running)
            return;
        actionProc.command = ["mullvad"].concat(args);
        actionProc.running = true;
    }

    function applyStatus(text) {
        const lines = text.split("\n");
        let head = "";
        for (const l of lines) {
            if (l.trim() !== "") {
                head = l.trim().toLowerCase();
                break;
            }
        }
        root.state = head.startsWith("connected") ? "connected"
            : head.startsWith("connecting") ? "connecting"
            : head.startsWith("disconnecting") ? "disconnecting"
            : head.startsWith("disconnected") ? "disconnected"
            : head.startsWith("blocked") ? "blocked"
            : head.startsWith("error") ? "error"
            : "unknown";
        root.relay = root.field(lines, "Relay");
        root.visibleLocation = root.field(lines, "Visible location");
    }

    // "    Relay:                  fi-hel-wg-101" -> "fi-hel-wg-101". The keys
    // contain spaces ("Visible location"), so split at the first colon.
    function field(lines, name) {
        for (const l of lines) {
            const i = l.indexOf(":");
            if (i < 0)
                continue;
            if (l.slice(0, i).trim() !== name)
                continue;
            return l.slice(i + 1).trim();
        }
        return "";
    }

    // "    Location:               city hel, fi, hostname fi-hel-wg-101" —
    // comma-separated: `city <code>`, the bare country code, `hostname <host>`.
    // A country-only constraint is `country se`, and `any` clears it.
    function applyConstraints(text) {
        const line = root.field(text.split("\n"), "Location");
        if (line === "" || line === "any") {
            root.country = "";
            root.city = "";
            root.host = "";
            return;
        }
        let cc = "";
        let ci = "";
        let ho = "";
        for (const part of line.split(",")) {
            const t = part.trim();
            if (t.startsWith("country "))
                cc = t.slice(8).trim();
            else if (t.startsWith("city "))
                ci = t.slice(5).trim();
            else if (t.startsWith("hostname "))
                ho = t.slice(9).trim();
            else if (/^[a-z]{2}$/.test(t))
                cc = t;
            else if (/^[a-z]{3}$/.test(t))
                ci = t;
            else if (t !== "" && t !== "any")
                ho = t;
        }
        root.country = cc;
        root.city = ci;
        root.host = ho;
    }

    // ── processes ──
    Process {
        id: probe
        running: false
        command: ["sh", "-c", "command -v mullvad"]
        onExited: (code) => {
            root.checked = true;
            root.available = (code === 0);
            if (!root.available) {
                root.daemonUp = false;
                return;
            }
            root.refresh();
            root.readSettings();
            root.loadRelays(false);
            root.loadFeatures();
        }
    }

    // The launcher, taskbar menu and network panel all need to know whether the
    // integration exists at all, and none of them may pay for a fork per open.
    // One `command -v` at Startup.warm (never at boot); every surface then reads
    // `available`/`daemonUp`.
    Connections {
        target: Startup
        function onWarmChanged() {
            if (Startup.warm)
                root.ensureReady();
        }
    }

    Timer {
        interval: 1500
        repeat: true
        running: root.active && root.available
        onTriggered: root.refresh()
    }

    Process {
        id: statusProc
        running: false
        command: ["mullvad", "status"]
        stdout: StdioCollector {
            onStreamFinished: root.applyStatus(this.text)
        }
        onExited: (code) => {
            root.daemonUp = (code === 0);
            if (code !== 0)
                root.state = "unknown";
        }
    }

    // `split-tunnel add/delete/clear` — no output worth parsing, the
    // authoritative list is re-read below.
    Process {
        id: splitProc
        running: false
        command: ["true"]
        onExited: () => root.refreshExcluded()
    }

    // `niri msg pick-window` blocks until the user clicks a window; its stdout
    // carries `PID: <n>`. Cancelling exits with no PID and nothing happens.
    Process {
        id: pickProc
        running: false
        command: ["niri", "msg", "pick-window"]
        stdout: StdioCollector {
            onStreamFinished: {
                // A picked window is a TOGGLE: picking an already bypassed
                // window stops bypassing it.
                const m = /^\s*PID:\s*(\d+)/m.exec(this.text);
                if (m)
                    root.togglePid(m[1]);
            }
        }
        onExited: () => {
            root.picking = false;
            root.refreshExcluded();
        }
    }

    // `mullvad split-tunnel list` prints "Excluded PIDs:" then one bare pid per
    // line and no names, so the name is read from /proc inside the same fork.
    Process {
        id: excludedProc
        running: false
        command: ["sh", "-c",
            "mullvad split-tunnel list | tail -n +2 | while read -r p; do "
            + "[ -n \"$p\" ] && printf '%s\\t%s\\n' \"$p\" \"$(cat /proc/\"$p\"/comm 2>/dev/null || echo ?)\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = [];
                for (const l of this.text.split("\n")) {
                    const t = l.trim();
                    const i = t.indexOf("\t");
                    if (i > 0)
                        out.push({ pid: t.slice(0, i), name: t.slice(i + 1) });
                }
                root.excluded = out;
            }
        }
    }

    Process {
        id: relayGetProc
        running: false
        command: ["mullvad", "relay", "get"]
        stdout: StdioCollector {
            onStreamFinished: root.applyConstraints(this.text)
        }
    }

    Process {
        id: modeGetProc
        running: false
        command: ["mullvad", "anti-censorship", "get"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = this.text.match(/mode:\s*([\w-]+)/);
                root.mode = m ? m[1] : "";
            }
        }
    }

    // Two processes, not one with a mode flag: StdioCollector's
    // onStreamFinished can fire after onExited, so a shared "which command
    // produced this stdout" property would parse `relay update` output as a
    // relay list and wipe the tree.
    Process {
        id: relayListProc
        running: false
        command: ["mullvad", "relay", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.relays = root.parseRelays(this.text);
                root.relaysLoaded = root.relays.length > 0;
            }
        }
        onExited: (code) => {
            root.relaysBusy = false;
            if (code !== 0)
                root.error = "relay list failed";
        }
    }

    // The relay list is the daemon's cached copy; this refreshes it from the
    // API (slow, network) and then re-reads it.
    Process {
        id: relayUpdateProc
        running: false
        command: ["mullvad", "relay", "update"]
        onExited: (code) => {
            if (code !== 0) {
                root.error = "relay update failed";
                root.relaysBusy = false;
                return;
            }
            root.loadRelays(false);
            root.featuresLoaded = false;
            root.loadFeatures();
        }
    }

    // `mullvad relay list` prints no protocol support, so the daemon's relay
    // cache file is read directly (same data `relay list` is rendered from).
    Process {
        id: featuresProc
        running: false
        command: ["cat", "/var/cache/mullvad-vpn/relays.json"]
        stdout: StdioCollector {
            onStreamFinished: root.applyFeatures(this.text)
        }
        onExited: (code) => {
            if (code !== 0)
                root.featuresLoaded = true;   // no cache: no filtering
        }
    }

    // connect / disconnect: the daemon answers immediately, the poll reports
    // the transition.
    Process {
        id: actionProc
        running: false
        command: ["true"]
        onExited: (code) => {
            if (code !== 0)
                root.error = "command failed";
            root.refresh();
        }
    }

    // relay set location / anti-censorship set mode.
    Process {
        id: settingProc
        running: false
        command: ["true"]
        stderr: StdioCollector {
            onStreamFinished: {
                const t = this.text.trim();
                if (t !== "")
                    root.error = t;
            }
        }
        onExited: (code) => {
            if (code !== 0 && root.error === "")
                root.error = "setting failed";
            // The daemon usually reconnects itself on a tunnel-affecting
            // setting; `reconnect` while disconnected is a documented no-op,
            // and skipping it while a transition is already running keeps us
            // from reconnecting twice.
            if (code === 0 && root.connected)
                root.action(["reconnect"]);
            root.readSettings();
            root.refresh();
        }
    }

    // One 1 MB read, parsed once into three hostname sets (the raw text is
    // dropped right after; only the sets stay). Re-read after a relay update
    // because that command rewrites this file.
    function loadFeatures() {
        if (root.featuresLoaded || featuresProc.running)
            return;
        featuresProc.running = true;
    }

    function applyFeatures(text) {
        root.featuresLoaded = true;
        try {
            const list = JSON.parse(text).wireguard.relays;
            const lwo = {};
            const quic = {};
            const ss = {};
            for (const r of list) {
                const f = r.features || {};
                if (f.lwo !== null && f.lwo !== undefined
                        || f.lwo_v2 !== null && f.lwo_v2 !== undefined)
                    lwo[r.hostname] = true;
                if (f.quic !== null && f.quic !== undefined)
                    quic[r.hostname] = true;
                const extra = r.shadowsocks_extra_addr_in;
                if (extra && extra.length > 0)
                    ss[r.hostname] = true;
            }
            root.lwoHosts = lwo;
            root.quicHosts = quic;
            root.ssHosts = ss;
        } catch (e) {
            console.log("Mullvad: relay cache parse failed: " + e);
        }
    }

    // Country line "Albania (al)", city line "\tTirana (tia) @ 41.3°N, ...",
    // relay line "\t\tal-tia-wg-001 (45.142.26.2, ...) - hosted by ...".
    function parseRelays(text) {
        const out = [];
        let country = null;
        let city = null;
        for (const raw of text.split("\n")) {
            if (raw.trim() === "")
                continue;
            const depth = raw.startsWith("\t\t") ? 2 : raw.startsWith("\t") ? 1 : 0;
            const line = raw.trim();
            if (depth === 0) {
                const m = line.match(/^(.*) \(([a-z]{2})\)$/);
                if (!m)
                    continue;
                country = { code: m[2], name: m[1], cities: [] };
                city = null;
                out.push(country);
            } else if (depth === 1 && country) {
                const m = line.match(/^(.*) \(([a-z]{3})\)/);
                if (!m)
                    continue;
                city = { code: m[2], name: m[1], hosts: [] };
                country.cities.push(city);
            } else if (depth === 2 && city) {
                const m = line.match(/^([\w-]+)/);
                if (m)
                    city.hosts.push(m[1]);
            }
        }
        return out;
    }
}
