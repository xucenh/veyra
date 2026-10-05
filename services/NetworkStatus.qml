pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Networking

Singleton {
    id: root

    // Named Net (not Network) to avoid clashing with Quickshell.Networking's
    // uncreatable Network type when both modules are imported.

    function deviceOf(kind: int): var {
        for (const d of Networking.devices.values)
            if (d.type === kind)
                return d;
        return null;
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
}
