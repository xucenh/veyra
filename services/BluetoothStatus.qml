pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth

Singleton {
    id: root

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool enabled: !!adapter && adapter.enabled
    readonly property bool blocked: !!adapter && adapter.state === BluetoothAdapterState.Blocked
    readonly property bool discovering: !!adapter && adapter.discovering

    readonly property var connectedDevices: Bluetooth.devices.values
    readonly property var knownDevices: adapter ? adapter.devices.values : []

    readonly property int connectedCount: connectedDevices.length

    function iconFor(device): string {
        if (!device)
            return "\u{f00af}";
        const ic = (device.icon || "").toLowerCase();
        if (ic.indexOf("headset") >= 0 || ic.indexOf("headphone") >= 0
            || ic.indexOf("audio") >= 0 || ic.indexOf("speaker") >= 0)
            return "\u{f02cb}";
        if (ic.indexOf("keyboard") >= 0)
            return "\u{f030c}";
        if (ic.indexOf("mouse") >= 0)
            return "\u{f037d}";
        if (ic.indexOf("phone") >= 0)
            return "\u{f03e3}";
        if (ic.indexOf("watch") >= 0)
            return "\u{f05f6}";
        return "\u{f00af}";
    }

    function statusFor(device): string {
        if (!device)
            return "";
        if (device.pairing)
            return "pairing...";
        if (device.connected)
            return "connected";
        if (device.paired || device.bonded)
            return "paired";
        return "available";
    }
}
