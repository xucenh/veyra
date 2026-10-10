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

    // Set only by an explicit user enable (panel toggle / control-center tile
    // via setWifiEnabled). Consumed into a scan when `ready` turns true — so
    // discovery starts when wifi is turned on, never on panel open and never
    // from boot-time stack init.
    property bool scanOnReady: false

    function setWifiEnabled(v) {
        if (v)
            scanOnReady = true;
        Networking.wifiEnabled = v;
    }

    onReadyChanged: {
        if (ready && scanOnReady) {
            scanOnReady = false;
            startScan();
        }
    }

    onWifiOffChanged: {
        if (wifiOff)
            scanOnReady = false;
    }

    function startScan() {
        if (!ready)
            return;
        scanning = true;
        wifiDevice.scannerEnabled = true;
        scanTimer.restart();
    }

    function stopScan() {
        scanTimer.stop();
        scanning = false;
        if (wifiDevice)
            wifiDevice.scannerEnabled = false;
    }

    Timer {
        id: scanTimer
        interval: root.scanWindowMs
        onTriggered: root.stopScan()
    }

    Connections {
        target: root.wifiDevice
        function onScannerEnabledChanged() {
            if (root.wifiDevice && !root.wifiDevice.scannerEnabled) {
                scanTimer.stop();
                root.scanning = false;
            }
        }
    }

    // ── Last-seen cache ──
    // Quickshell drops WifiNetwork objects when the scanner stops, so the
    // panel would empty the moment a scan ends. Instead every live network is
    // snapshotted to plain data (never object refs — the objects may be
    // destroyed) and stale entries stay listed until a later scan refreshes
    // them. Tapping a stale row just re-scans to bring it back live.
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
                out.push({ name: ssid, security: n.security, known: !!n.known, stale: true });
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
    property bool nmcliAvailable: false

    Process {
        id: nmcliCheck
        running: true
        command: ["sh", "-c", "command -v nmcli"]
        onExited: (code) => root.nmcliAvailable = (code === 0)
    }
}
