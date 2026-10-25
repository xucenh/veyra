pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking

Singleton {
    id: root

    // Named Net (not Network) to avoid clashing with Quickshell.Networking's
    // uncreatable Network type when both modules are imported.

    function deviceOf(kind: int): var {
        // Prefer the connected device: machines often expose several wired
        // interfaces (virtual bridges, down NICs) and the first one in the
        // list may not be the live ethernet link.
        var fallback = null;
        for (const d of Networking.devices.values) {
            if (d.type !== kind)
                continue;
            if (d.connected)
                return d;
            if (!fallback)
                fallback = d;
        }
        return fallback;
    }

    readonly property var wifiDevice: deviceOf(DeviceType.Wifi)
    readonly property var wiredDevice: deviceOf(DeviceType.Wired)

    readonly property bool wiredConnected: !!wiredDevice && wiredDevice.connected
    readonly property bool wifiHardwareBlocked: !Networking.wifiHardwareEnabled
    readonly property bool wifiOff: !Networking.wifiEnabled || wifiHardwareBlocked
    readonly property bool wifiConnected: !!wifiDevice && wifiDevice.connected

    // "wired" | "wifi" | "wifi-off" | "wifi-disconnected"
    readonly property string status: {
        if (wiredConnected)
            return "wired";
        if (wifiOff)
            return "wifi-off";
        if (wifiConnected)
            return "wifi";
        return "wifi-disconnected";
    }

    // SVG icon dir (icons/network/): tray/row/tile use file paths, not glyphs.
    readonly property string iconDir: Quickshell.shellDir + "/icons/network"

    // Bucket 0..1 signal strength into excellent/good/quarter/weak.
    function strengthName(strength: real): string {
        if (strength > 0.75)
            return "excellent";
        if (strength > 0.5)
            return "good";
        if (strength > 0.25)
            return "quarter";
        return "weak";
    }

    // Nonet = connected to wifi but no internet (Limited/Portal/None).
    readonly property bool noInternet: {
        const c = Networking.connectivity;
        return c === NetworkConnectivity.Limited
            || c === NetworkConnectivity.Portal
            || c === NetworkConnectivity.None;
    }

    // Strength of the currently connected network (0 when none).
    // NOTE: signalStrength lives on each WifiNetwork, NOT on WifiDevice —
    // reading it off the device yields undefined -> 0 -> always "weak".
    readonly property real connectedStrength: {
        if (!wifiDevice)
            return 0;
        for (const n of wifiDevice.networks.values)
            if (n.connected)
                return n.signalStrength;
        return 0;
    }

    // Tray icon: wired > wifi-off > wifi-connected > wifi-idle.
    readonly property string trayIcon: {
        if (wiredConnected)
            return iconDir + "/ethernet.svg";
        if (wifiOff)
            return iconDir + "/wifi-off.svg";
        if (wifiConnected)
            return wifiIcon(connectedStrength, false, noInternet);
        return iconDir + "/wifi-idle.svg";
    }

    // Row icon for a scanned wifi network. Secure variant only for
    // unconnected networks needing a password; connected shows plain/non.
    function wifiIcon(strength: real, secure: bool, nonet: bool): string {
        let name = "wifi-" + strengthName(strength);
        if (nonet)
            name += "-nonet";
        else if (secure)
            name += "-secure";
        return iconDir + "/" + name + ".svg";
    }

    // Discovery owns a scan window (mirrors BluetoothStatus): `scanning` is our
    // intent flag, cleared when the scan window elapses or the device stops the
    // scanner. No adapter power-state hazard like bluetooth, but keeps the
    // refresh button spinner logic identical across panels.
    readonly property bool ready: !!wifiDevice && Networking.wifiEnabled
        && !wifiHardwareBlocked
    property bool scanning: false
    readonly property int scanWindowMs: 20000

    // ── Startup discovery ──
    // ONE background scan runs shortly after the shell starts (and whenever
    // wifi becomes ready again), so the panel's first open already shows the
    // networks around instead of an empty list. The results are kept in memory
    // (savedNetworks below) for the shell's lifetime: a new shell scans again,
    // so nothing has to be persisted to disk. Panel opens never refresh the
    // list — the refresh button is the only update path — except for the
    // one-time bootstrap in ensureDiscovery() while the cache is still empty.
    // The delay lets NetworkManager finish enumerating devices first: asking
    // too early makes the scan request bounce and the panel stays blank.
    readonly property int startupScanDelayMs: 2500

    // Set only by an explicit user enable (panel toggle / control-center tile
    // via setWifiEnabled). Consumed into an immediate scan when `ready` turns
    // true, so turning wifi on shows results without waiting for the startup
    // delay (and without the user having to press refresh).
    property bool scanOnReady: false

    function setWifiEnabled(v) {
        if (v)
            scanOnReady = true;
        Networking.wifiEnabled = v;
    }

    Component.onCompleted: root.armStartupScan()

    onReadyChanged: {
        if (!ready)
            return;
        if (scanOnReady) {
            scanOnReady = false;
            startScan();
        } else {
            armStartupScan();
        }
    }

    onWifiOffChanged: {
        if (wifiOff)
            scanOnReady = false;
    }

    function armStartupScan() {
        if (!ready || scanning)
            return;
        startupScanTimer.restart();
    }

    // Panel-open hook: bootstrap a scan ONLY when there is nothing cached to
    // show (fresh shell that beat the startup delay, or wifi enabled while the
    // shell was already running). A populated cache is left alone, so
    // reopening the panel never churns the radio.
    function ensureDiscovery() {
        if (!ready || scanning || savedNetworks.length > 0)
            return;
        startScan();
    }

    function startScan() {
        if (!ready)
            return;
        startupScanTimer.stop();
        scanning = true;
        wifiDevice.scannerEnabled = true;
        scanTimer.restart();
    }

    function stopScan() {
        scanTimer.stop();
        // Freeze the final results BEFORE disabling the scanner: quickshell
        // drops the WifiNetwork objects when scanning stops, and savedNetworks
        // is all the panel has to show afterwards.
        snapshot();
        scanning = false;
        if (wifiDevice)
            wifiDevice.scannerEnabled = false;
    }

    Timer {
        id: scanTimer
        interval: root.scanWindowMs
        onTriggered: root.stopScan()
    }

    // One-shot: fires after the shell settled / wifi became ready. Restarted by
    // armStartupScan(); stopped the moment any scan starts.
    Timer {
        id: startupScanTimer
        interval: root.startupScanDelayMs
        onTriggered: {
            if (root.ready && !root.scanning)
                root.startScan();
        }
    }

    Connections {
        target: root.wifiDevice
        function onScannerEnabledChanged() {
            if (root.wifiDevice && !root.wifiDevice.scannerEnabled) {
                scanTimer.stop();
                // Capture the last live list before the backend hides it.
                root.snapshot();
                root.scanning = false;
            }
        }
    }

    // ── Last-seen cache ──
    // Quickshell hides WifiNetwork entries when the scanner stops (its NM
    // backend only exposes a network while `scanning || connected || known`),
    // so the panel would empty the moment a scan ends. Instead every live
    // network is snapshotted to plain data (never object refs — the objects may
    // be destroyed) and the snapshot is what the panel lists between scans.
    // It carries the last-seen strength so cached rows keep their real icon,
    // and a later scan refreshes it entry by entry.
    property var savedNetworks: []
    readonly property int savedCap: 50

    function snapshot() {
        const seen = ({});
        const out = [];
        if (wifiDevice) {
            for (const n of wifiDevice.networks.values) {
                const ssid = n.name || "";
                if (!ssid || seen[ssid])
                    continue;
                seen[ssid] = true;
                out.push({
                    name: ssid,
                    security: n.security,
                    known: !!n.known,
                    strength: n.signalStrength,
                    stale: true
                });
            }
        }
        for (const s of root.savedNetworks) {
            if (!s || !s.name || seen[s.name])
                continue;
            seen[s.name] = true;
            out.push(s);
        }
        root.savedNetworks = out.slice(0, root.savedCap);
    }

    Connections {
        target: root.wifiDevice ? root.wifiDevice.networks : null
        function onValuesChanged() {
            root.snapshot();
        }
    }

    // ── Manual add needs nmcli (quickshell has no add-connection API) ──
    // Probed on the first network-panel open, not at boot: it is only used to
    // decide whether the "add" button is shown, and the fork was pure startup
    // cost on a path most sessions never touch.
    property bool nmcliAvailable: false
    property bool nmcliChecked: false

    function ensureNmcli() {
        if (root.nmcliChecked || nmcliCheck.running)
            return;
        nmcliCheck.running = true;
    }

    Process {
        id: nmcliCheck
        running: false
        command: ["sh", "-c", "command -v nmcli"]
        onExited: (code) => {
            root.nmcliChecked = true;
            root.nmcliAvailable = (code === 0);
        }
    }
}
