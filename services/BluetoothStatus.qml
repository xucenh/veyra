pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import qs.services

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

    // Devices of the default adapter that are CURRENTLY connected. Filtered on
    // purpose: `Bluetooth.devices.values` is every device the stack knows, so
    // using it here made the control-center tile label whichever device came
    // first (idle or not) and made `hasAudioConnected` true with no audio
    // device actually connected.
    readonly property var connectedDevices: {
        const src = adapter ? adapter.devices.values : [];
        const out = [];
        for (const d of src) {
            if (d.connected)
                out.push(d);
        }
        return out;
    }
    readonly property var knownDevices: adapter ? adapter.devices.values : []
    readonly property int connectedCount: connectedDevices.length
    readonly property int knownCount: knownDevices.length

    // SVG icon dir (icons/bluetooth/): tray uses file paths, not glyphs.
    // off = adapter off/blocked, on = idle, active = transferring data.
    readonly property string iconDir: Quickshell.shellDir + "/icons/bluetooth"

    // True when the device looks like an audio sink (freedesktop `.icon`).
    function isAudio(device): bool {
        if (!device)
            return false;
        const ic = (device.icon || "").toLowerCase();
        return ic.indexOf("headset") >= 0 || ic.indexOf("headphone") >= 0
            || ic.indexOf("audio") >= 0 || ic.indexOf("speaker") >= 0;
    }

    readonly property bool hasAudioConnected: {
        for (const d of connectedDevices)
            if (isAudio(d))
                return true;
        return false;
    }

    // BlueZ-visible activity: a pair/connect/disconnect in flight. BlueZ
    // exposes no byte counters, so real payload traffic (OBEX file transfer)
    // is invisible here; consumers OR this with audio+playing for `active`.
    readonly property bool busy: {
        for (const d of knownDevices)
            if (d.pairing || d.state === BluetoothDeviceState.Connecting
                || d.state === BluetoothDeviceState.Disconnecting)
                return true;
        return false;
    }

    // Active = data flowing as far as BlueZ/MPRIS can show: a pair/connect
    // in flight (busy), or an audio device connected while media plays
    // (music streaming). Plain connected-but-idle stays `on`.
    readonly property bool transferring: busy
        || (hasAudioConnected && Media.isPlaying)

    // Single shared pick for tray + control-center tile.
    readonly property string stateIcon: {
        if (blocked || !enabled)
            return iconDir + "/bluetooth-off.svg";
        if (transferring)
            return iconDir + "/bluetooth-active.svg";
        return iconDir + "/bluetooth-on.svg";
    }

    // Same grouping as the wifi panel: connected first, then saved/known
    // (paired, bonded or trusted), then the rest of the discovered devices;
    // alphabetical inside a group (Bluetooth exposes no signal strength to
    // rank by). Reading device fields inside the binding makes the list
    // re-evaluate when a device connects/pairs/renames.
    readonly property var sortedDevices: {
        if (!adapter)
            return [];
        const arr = adapter.devices.values.slice();

        const rank = d => d.connected
            ? 0
            : ((d.paired || d.bonded || d.trusted) ? 1 : 2);
        const nameOf = d => String(d.name || d.deviceName || "");

        arr.sort((a, b) => {
            const ra = rank(a);
            const rb = rank(b);
            if (ra !== rb)
                return ra - rb;
            return nameOf(a).localeCompare(nameOf(b));
        });
        return arr;
    }

    // Discovery is owned here so every caller goes through the power-state gate
    // above (the panel, the tray, future IPC). `scanning` is our intent; it
    // clears when BlueZ stops discovery on its own or the window elapses.
    property bool scanning: false
    readonly property int scanWindowMs: 20000

    // Set only by an explicit user enable (panel toggle / control-center
    // tile via setEnabled). The next power-on completion consumes it into a
    // scan — so discovery starts when bluetooth is enabled, never on panel
    // open and never from boot-time stack init.
    property bool scanOnReady: false

    function setEnabled(v) {
        if (!adapter)
            return;
        if (v)
            scanOnReady = true;
        adapter.enabled = v;
    }

    onReadyChanged: {
        if (ready && scanOnReady) {
            scanOnReady = false;
            startScan();
        }
    }

    onEnabledChanged: {
        if (!enabled)
            scanOnReady = false;
    }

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

    // Trust + connect in one step (mirrors DankMaterialShell's
    // connectDeviceWithTrust): trusted devices may reconnect themselves, so a
    // freshly bonded device stays usable without a second manual trust tap.
    function connectWithTrust(device) {
        if (!device)
            return;
        device.trusted = true;
        device.connect();
    }

    // Whether the pair action makes sense (mirrors DankMaterialShell's
    // canConnect): already-known, in-flight, or blocked devices cannot pair.
    function canConnect(device) {
        return !!device && !device.paired && !device.bonded
            && !device.pairing && !device.blocked;
    }

    // Single entry point for the connect/disconnect/pair/cancel button.
    // NOTE (from DankMaterialShell's pairDevice): quickshell implements no
    // BlueZ agent, so explicit pair() only bonds devices that need no
    // passcode. Trust + connect lets BlueZ pair implicitly during connect
    // instead — pair() is never called from here.
    function activate(device) {
        if (!device)
            return;
        if (device.pairing) {
            device.cancelPair();
        } else if (device.connected) {
            device.disconnect();
        } else if (device.paired || device.bonded) {
            connectWithTrust(device);
        } else if (!device.blocked) {
            connectWithTrust(device);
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

    function statusFor(device): string {
        if (!device)
            return "";
        // Pairing usually keeps state Disconnected, so check it before the
        // state switch or an in-flight pairing reads as "available".
        if (device.pairing)
            return "pairing\u2026";
        if (device.blocked)
            return "blocked";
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
