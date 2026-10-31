pragma Singleton

import QtQuick
import Quickshell
import qs.services

// Mullvad VPN — thin view over the daemon ADAPTER (qsnative/src/mullvad.rs).
//
// Every CLI invocation, its parser, the per-relay feature sets and the 1.5 s
// status poll live in Rust now; this singleton only mirrors two pushed
// snapshots and sends ops:
//   `store\tmullvad\t<json>`        tunnel state, constraints, split-tunnel list
//   `store\tmullvadRelays\t<json>`  relay tree + the tree filtered for `mode`
// Ops are fire-and-forget (`Store.rpc`); the answer that matters arrives as the
// push. Nothing runs at boot: `probe` is sent at `Startup.warm`, `start` opens
// the poll while the network panel is open and `stop` closes it, so a closed
// panel costs no forks at all.
Singleton {
    id: root

    // ── availability / tunnel (pushed) ──
    property bool checked: false
    property bool available: false
    property bool daemonUp: false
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

    // ── settings (pushed; the daemon reads them back after every write) ──
    property string country: ""     // two-letter code, "" = any location
    property string city: ""        // three-letter code
    property string host: ""        // relay hostname
    property string mode: ""        // anti-censorship mode
    property string modeFeature: "" // "lwo"/"quic"/"shadowsocks" or ""

    readonly property var modeOptions: ["auto", "off", "wireguard-port",
        "udp2tcp", "shadowsocks", "quic", "lwo"]

    // ── split tunneling (live PIDs; app rules are Settings.mullvadBypass) ──
    property var excluded: []       // [{ pid, name }]
    property string notice: ""      // one-line result of the last bypass action
    property bool picking: false    // the daemon's `niri msg pick-window` is up

    // ── relay tree (pushed) ──
    property var relays: []
    property var filteredRelays: []
    property bool relaysLoaded: false
    property bool featuresLoaded: false
    property bool relaysBusy: false
    property string error: ""

    // Panel open => the daemon polls. Closed => no forks at all.
    property bool active: false
    onActiveChanged: root._op(root.active ? "start" : "stop")

    // The warm probe is sent once; the daemon's `checked` only flips when its
    // answer is pushed back.
    property bool _probed: false

    function _op(name, args) {
        Store.rpc("mullvad." + name, args || {});
    }

    function ensureReady() {
        if (root._probed)
            return;
        root._probed = true;
        root._op("probe");
    }

    function refresh() {
        if (root.checked && root.available)
            root._op("refresh");
    }

    function refreshExcluded() {
        if (root.available)
            root._op("excluded");
    }

    function excludePid(pid) {
        const p = Number(pid) || 0;
        if (p > 0 && root.available)
            root._op("split", { op: "add", pid: p });
    }

    function unexcludePid(pid) {
        const p = Number(pid) || 0;
        if (p > 0 && root.available)
            root._op("split", { op: "delete", pid: p });
    }

    function clearExcluded() {
        if (root.available)
            root._op("split", { op: "clear" });
    }

    // The bypass affordances are TOGGLES: a pid either bypasses or it does not.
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
        if (p > 0 && root.available)
            root._op("split", { op: "toggle", pid: p });
    }

    // `niri msg pick-window` blocks in the daemon until a window is clicked and
    // toggles that exact pid. Cancelling is a no-op. `picking` is set
    // OPTIMISTICALLY: the daemon's push lands a tick later, and NetworkPanel
    // must see the pick as started before then (it reopens the panel when
    // `picking` goes false, and treats "not picking right after the request" as
    // a refusal).
    function pickWindow() {
        if (!root.available || root.picking)
            return;
        root.picking = true;
        root._op("pick");
    }

    // Settings change rarely, so they are read on open + after a write (the
    // daemon does that inside the op), never on the status poll.
    function loadRelays(update) {
        if (root.available)
            root._op("relays", { update: update === true });
    }

    function connect() {
        if (root.available && !root.up)
            root._op("action", { cmd: "connect" });
    }

    function disconnect() {
        if (root.available && root.state !== "disconnected")
            root._op("action", { cmd: "disconnect" });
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
        root._op("set", { kind: "location", country: cc, city: ci, host: host });
    }

    function setMode(m) {
        if (!root.available || m === "")
            return;
        root._op("set", { kind: "mode", mode: m });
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

    function applyState(d) {
        root.checked = d.checked === true;
        root.available = d.available === true;
        root.daemonUp = d.daemonUp === true;
        root.state = d.state || "unknown";
        root.relay = d.relay || "";
        root.visibleLocation = d.visibleLocation || "";
        root.country = d.country || "";
        root.city = d.city || "";
        root.host = d.host || "";
        root.mode = d.mode || "";
        root.modeFeature = d.modeFeature || "";
        root.excluded = d.excluded || [];
        root.relaysBusy = d.relaysBusy === true;
        root.picking = d.picking === true;
        root.notice = d.notice || "";
        root.error = d.error || "";
    }

    function applyRelays(d) {
        root.relays = d.relays || [];
        root.filteredRelays = d.filteredRelays || [];
        root.relaysLoaded = d.relaysLoaded === true;
        root.featuresLoaded = d.featuresLoaded === true;
        root.modeFeature = d.modeFeature || "";
    }

    Component.onCompleted: {
        Store.on("mullvad", d => root.applyState(d));
        Store.on("mullvadRelays", d => root.applyRelays(d));
    }

    // The launcher, taskbar menu and network panel all need to know whether the
    // integration exists at all, and none of them may pay for a fork per open.
    // One probe at Startup.warm (never at boot); every surface then reads
    // `available`/`daemonUp`.
    Connections {
        target: Startup
        function onWarmChanged() {
            if (Startup.warm)
                root.ensureReady();
        }
    }
}
