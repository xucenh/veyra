import QtQuick
import Quickshell
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import qs.services
import qs.components.Networking
import qs.components.ControlCenter

// Control center: a 2x3 grid of quick toggles plus a media placeholder.
// Opened by right-clicking empty bar space.
//
// Tile mapping:
//   1 network  left: toggle wifi   right: open NetworkPanel
//   2 bluetooth left: toggle adapter right: open BluetoothPanel
//   3 power    left: cycle profile right: open PowerPanel
//   4 night    left: toggle night light  right: open NightLightPanel
//   5 dnd      left: toggle notifications do-not-disturb  right: open NotificationPanel
//   6 display  left/right: open DisplayPanel
//
// State is shown by the glyph and the button colour (active = `primary` fill +
// `on_primary` content). No text labels: the network/bluetooth tiles show only
// the currently connected device name (blank when off/disconnected).
// Host content inside PopupHost (not a window). Panel requests go straight
// to the host (swap, no close+reopen); see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    function focusFirst() {
    }

    readonly property int padding: 14
    readonly property int tileGap: 8
    readonly property int columns: 3
    readonly property int tileWidth: Math.round(
        (contentWidth - root.padding * 2 - root.tileGap * (root.columns - 1)) / root.columns)
    readonly property int tileHeight: Math.round(root.tileWidth * 0.82)

    property real contentWidth: 340
    property real contentHeight: layout.implicitHeight + root.padding * 2

    // Cycle power-saver -> balanced -> performance -> power-saver, skipping
    // performance when the platform does not expose it.
    function cyclePower() {
        const P = PowerProfile;
        const current = PowerProfiles.profile;
        if (current === P.PowerSaver) {
            PowerProfiles.profile = P.Balanced;
        } else if (current === P.Balanced) {
            PowerProfiles.profile = PowerProfiles.hasPerformanceProfile
                ? P.Performance : P.PowerSaver;
        } else {
            PowerProfiles.profile = P.PowerSaver;
        }
    }

    // Glyph per profile: saver, balanced, performance.
    readonly property string powerGlyph: {
        const P = PowerProfile;
        switch (PowerProfiles.profile) {
        case P.PowerSaver: return "\udb83\ude63";
        case P.Performance: return "\udb81\udcc5";
        default: return "\uf24e";
        }
    }

    // Connected wifi network name, "" when wired/off/disconnected.
    readonly property string wifiDetail: {
        if (NetStatus.status !== "wifi" || !NetStatus.wifiDevice)
            return "";
        const nets = NetStatus.wifiDevice.networks.values;
        for (const n of nets)
            if (n.connected)
                return n.name;
        return "";
    }

    readonly property string networkIconSource: {
        if (NetStatus.status === "wired")
            return NetStatus.iconDir + "/ethernet.svg";
        if (NetStatus.status === "wifi-off")
            return NetStatus.iconDir + "/wifi-off.svg";
        if (NetStatus.wifiConnected)
            return NetStatus.wifiIcon(NetStatus.connectedStrength, false, NetStatus.noInternet);
        return NetStatus.iconDir + "/wifi-idle.svg";
    }

    // Name of the network/device shown under the glyph, "" when not connected.
    readonly property string networkDetail: {
        if (NetStatus.status === "wired")
            return NetStatus.wiredDevice ? NetStatus.wiredDevice.name : "wired";
        return root.wifiDetail;
    }

    // Name of the connected device shown under the glyph, "" when none is
    // connected. An audio device wins (headphones are what the tile is for);
    // otherwise the first connected device.
    readonly property string bluetoothDetail: {
        if (!BluetoothStatus.enabled || BluetoothStatus.connectedCount === 0)
            return "";
        for (const d of BluetoothStatus.connectedDevices) {
            if (BluetoothStatus.isAudio(d))
                return d.name || d.deviceName || "";
        }
        const d = BluetoothStatus.connectedDevices[0];
        return d ? (d.name || d.deviceName || "") : "";
    }

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.tileGap
        height: Math.max(implicitHeight, 0)

        // Focus holder (no input field here): gives the window a focus target
        // so Esc reaches us and closes the host.
        Item {
            width: parent.width
            height: 0
            focus: root.active
            Keys.onEscapePressed: root.host.close()
        }

        Grid {
            width: layout.width
            columns: root.columns
            rowSpacing: root.tileGap
            columnSpacing: root.tileGap

            ControlTile {
                width: root.tileWidth
                height: root.tileHeight
                barHeight: root.barHeight
                glyph: ""
                iconSource: root.networkIconSource
                detail: root.networkDetail
                active: Networking.wifiEnabled && !NetStatus.wifiHardwareBlocked
                onActivated: {
                    if (!NetStatus.wifiHardwareBlocked)
                        NetStatus.setWifiEnabled(!Networking.wifiEnabled);
                }
                onSecondaryActivated: root.requestPanel("network")
            }

            ControlTile {
                width: root.tileWidth
                height: root.tileHeight
                barHeight: root.barHeight
                glyph: ""
                iconSource: BluetoothStatus.stateIcon
                detail: root.bluetoothDetail
                active: BluetoothStatus.enabled
                onActivated: {
                    if (BluetoothStatus.hasAdapter)
                        BluetoothStatus.setEnabled(!BluetoothStatus.enabled);
                }
                onSecondaryActivated: root.requestPanel("bluetooth")
            }

            ControlTile {
                width: root.tileWidth
                height: root.tileHeight
                barHeight: root.barHeight
                glyph: root.powerGlyph
                active: PowerProfiles.profile !== PowerProfile.Balanced
                onActivated: root.cyclePower()
                onSecondaryActivated: root.requestPanel("power")
            }

            ControlTile {
                width: root.tileWidth
                height: root.tileHeight
                barHeight: root.barHeight
                glyph: "\u{f0594}"
                active: NightLight.enabled
                onActivated: NightLight.toggle()
                onSecondaryActivated: root.requestPanel("nightlight")
            }

            ControlTile {
                width: root.tileWidth
                height: root.tileHeight
                barHeight: root.barHeight
                glyph: ""
                iconSource: Notifications.stateIcon
                active: Notifications.doNotDisturb
                onActivated: Notifications.doNotDisturb = !Notifications.doNotDisturb
                onSecondaryActivated: root.requestPanel("notifications")
            }

            ControlTile {
                width: root.tileWidth
                height: root.tileHeight
                barHeight: root.barHeight
                glyph: "\u{f0379}"
                onActivated: root.requestPanel("display")
                onSecondaryActivated: root.requestPanel("display")
            }
        }

        // Media player placeholder, on its own surface container.
        Rectangle {
            width: layout.width
            implicitHeight: media.implicitHeight + root.padding * 2
            radius: 24
            color: Colors.surface_container_low

            MediaBlock {
                id: media
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: root.padding
                barHeight: root.barHeight
                onPanelRequested: root.requestPanel("media")
            }
        }
    }

    // The panels live in the shared host: swap content in place, keeping the
    // single surface, position and focus grab alive — the new panel opens at
    // THIS seat, not under its own tray icon. current is synced AFTER the
    // swap (the shell router skips hosts already showing it), so later
    // same-name toggles close correctly instead of needing two presses.
    function requestPanel(name) {
        root.host.openPanelInPlace(name);
        Panels.current = name;
    }
}
