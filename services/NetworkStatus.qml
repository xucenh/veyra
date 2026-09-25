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

    function strengthIcon(strength: real): string {
        if (strength > 0.75)
            return "\u{f0926}";
        if (strength > 0.5)
            return "\u{f0925}";
        if (strength > 0.25)
            return "\u{f0922}";
        return "\u{f0921}";
    }
}
