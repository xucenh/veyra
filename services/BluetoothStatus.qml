pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth

Singleton {
    id: root

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool hasAdapter: !!adapter
    readonly property int adapterState: adapter ? adapter.state : BluetoothAdapterState.Disabled
    readonly property bool enabled: !!adapter && adapter.enabled
    readonly property bool blocked: adapterState === BluetoothAdapterState.Blocked

    // Scanning/adapter writes are only safe once the adapter has fully powered
    // on. Touching `discovering` during Enabling/Disabling makes BlueZ reject it
    // with "Resource Not Ready". Gate everything on this.
    readonly property bool ready: adapterState === BluetoothAdapterState.Enabled

    readonly property var connectedDevices: Bluetooth.devices.values
    readonly property var knownDevices: adapter ? adapter.devices.values : []
    readonly property int connectedCount: connectedDevices.length
    readonly property int knownCount: knownDevices.length

    // Connected first, then paired/bonded, then available; alphabetical inside
    // each group. Reading device fields inside the binding makes the list
    // re-evaluate when a device connects/pairs/renames.
    readonly property var sortedDevices: {
        if (!adapter)
            return [];
        const arr = adapter.devices.values.slice();
        arr.sort((a, b) => {
            if (a.connected !== b.connected)
                return a.connected ? -1 : 1;
            const ap = a.paired || a.bonded;
            const bp = b.paired || b.bonded;
            if (ap !== bp)
                return ap ? -1 : 1;
            const an = (a.name || a.deviceName || "").toLowerCase();
            const bn = (b.name || b.deviceName || "").toLowerCase();
            return an.localeCompare(bn);
        });
        return arr;
    }

    // Discovery is owned here so every caller goes through the power-state gate
    // above (the panel, the tray, future IPC). `scanning` is our intent; it
    // clears when BlueZ stops discovery on its own or the window elapses.
    property bool scanning: false
    readonly property int scanWindowMs: 20000

    function startScan() {
        if (!ready)
            return;
        scanning = true;
        adapter.discovering = true;
        scanTimer.restart();
    }

    function stopScan() {
        scanTimer.stop();
        scanning = false;
        if (adapter && adapterState === BluetoothAdapterState.Enabled)
            adapter.discovering = false;
    }

    // Single entry point for the connect/disconnect/pair/cancel button.
    function activate(device) {
        if (!device)
            return;
        if (device.pairing) {
            device.cancelPair();
        } else if (device.connected) {
            device.disconnect();
        } else if (device.paired || device.bonded) {
            device.connect();
        } else {
            device.pair();
        }
    }

    Timer {
        id: scanTimer
        interval: root.scanWindowMs
        onTriggered: root.stopScan()
    }

    Connections {
        target: root.adapter

        function onDiscoveringChanged() {
            if (root.adapter && !root.adapter.discovering) {
                scanTimer.stop();
                root.scanning = false;
            }
        }

        function onStateChanged() {
            if (root.scanning && root.adapterState !== BluetoothAdapterState.Enabled)
                root.stopScan();
        }
    }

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
        switch (device.state) {
        case BluetoothDeviceState.Connecting:
            return device.pairing ? "pairing\u2026" : "connecting\u2026";
        case BluetoothDeviceState.Disconnecting:
            return "disconnecting\u2026";
        case BluetoothDeviceState.Connected:
            return "connected";
        }
        return "available";
    }
}
