import QtQuick
import Quickshell
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import qs.services
import qs.components.Networking
import qs.components.ControlCenter

// Control center: the full media player on the left (dynamic-island mode
// only; in plain bar mode the standalone player panel owns it), three rows of
// two quick toggles on the right, both columns the same height. Opened by
// right-clicking empty bar space.
//
// Tile mapping (row-major):
//   1 network  left: toggle wifi   right: open NetworkPanel
//   2 bluetooth left: toggle adapter right: open BluetoothPanel
//   3 power    left: cycle profile right: open PowerPanel
//   4 night    left: toggle night light  right: open NightLightPanel
//   5 dnd      left: toggle notifications do-not-disturb  right: open NotificationPanel
//   6 display  left/right: open DisplayPanel
//
// Keyboard first (vim-flavoured: plain key opens the panel, Shift toggles the
// thing in place):
//   w network panel      W wifi on/off
//   b bluetooth panel    B bluetooth on/off
//   n notifications      N do-not-disturb
//   p power panel        P cycle power mode
//   d display panel
//   e night light panel  E night light on/off
//
// A tile-opened panel covers this one, so Esc there steps back here (the
// host's drill-down stack); Ctrl+C closes the whole popup from any depth.
//
// State is shown by the glyph and the tile colour (active = `primary` fill +
// `on_primary` content). The text beside the icon is the tile label, or the
// connected network/device name when there is one.
// Host content inside PopupHost (not a window). Panel requests go straight
// to the host (swap, no close+reopen); see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    function focusFirst() {
        keys.forceActiveFocus();
    }

    readonly property int padding: 14
    readonly property int tileGap: 8
    readonly property int columns: 2
    // Keep the tile width the 720px layout gave us: squeezing the player must
    // not stretch the buttons. The player is 1.4x narrower than their block,
    // and the panel width is just the sum of the parts (622px).
    readonly property int tileWidth: 167
    readonly property int gridWidth: root.columns * root.tileWidth
        + root.tileGap * (root.columns - 1)
    readonly property int playerWidth: Math.round(root.gridWidth / 1.4)
    // Thin rows: icon + one line of text.
    readonly property int tileHeight: Math.round(root.barHeight * 1.5)

    // Plain bar mode has the standalone player panel; only the dynamic island
    // shows the player inside the control center, so the width drops by the
    // player column + gap when it is hidden.
    readonly property bool showPlayer: Settings.dynamicIslandMode
    property real contentWidth: root.padding * 2 + root.gridWidth
        + (root.showPlayer ? root.tileGap + root.playerWidth : 0)
    property real contentHeight: layout.implicitHeight + root.padding * 2

    // Cycle power-saver -> balanced -> performance -> power-saver, skipping
    // performance when the platform does not expose it. PowerMode also applies
    // the niri config and the shell's own shadow/animation rule.
    function cyclePower() {
        PowerMode.cycle();
    }

    // The panel keymap. Dispatch on event.text so Shift alone selects the
    // uppercase (toggle) action; a real modifier means another shortcut and
    // must not fire here. Auto-repeat is dropped: holding W must not flap the
    // radio.
    function handleKey(event) {
        if (event.isAutoRepeat)
            return;
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
            return;
        switch (event.text) {
        case "w":
            root.requestPanel("network");
            break;
        case "W":
            if (!NetStatus.wifiHardwareBlocked)
                NetStatus.setWifiEnabled(!Networking.wifiEnabled);
            break;
        case "b":
            root.requestPanel("bluetooth");
            break;
        case "B":
            if (BluetoothStatus.hasAdapter)
                BluetoothStatus.setEnabled(!BluetoothStatus.enabled);
            break;
        case "n":
            root.requestPanel("notifications");
            break;
        case "N":
            Notifications.doNotDisturb = !Notifications.doNotDisturb;
            break;
        case "p":
            root.requestPanel("power");
            break;
        case "P":
            root.cyclePower();
            break;
        case "d":
            root.requestPanel("display");
            break;
        case "e":
            root.requestPanel("nightlight");
            break;
        case "E":
            NightLight.toggle();
            break;
        default:
            return;
        }
        event.accepted = true;
    }

    // SVG icon for the active mode (icons/power/).
    readonly property string powerIcon: PowerMode.modeIcon(PowerMode.mode)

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

    // Name of the network shown in the tile, "" when not connected.
    readonly property string networkDetail: {
        if (NetStatus.status === "wired")
            return NetStatus.wiredDevice ? NetStatus.wiredDevice.name : "wired";
        return root.wifiDetail;
    }

    // Name of the connected device shown in the tile, "" when none is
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
        // so Esc reaches us and closes the host. All panel keys land here:
        // nothing below takes focus, so this item owns every key press.
        Item {
            id: keys
            width: parent.width
            height: 0
            focus: root.active
            Keys.onEscapePressed: root.host.dismiss()
            Keys.onPressed: event => root.handleKey(event)
        }

        Row {
            width: layout.width
            spacing: root.tileGap

            // Full media player on the left (island mode only), on its own
            // surface container.
            Rectangle {
                width: root.playerWidth
                visible: root.showPlayer
                // Same total height as the three toggle rows on the right.
                height: toggles.implicitHeight
                radius: Radii.fixed(24)
                color: Settings.innerSurface(Colors.surface_container_low)

                MediaPlayerContent {
                    id: media
                    anchors.fill: parent
                    barHeight: root.barHeight
                    active: root.active && root.showPlayer
                }
            }

            Grid {
                id: toggles
                width: root.gridWidth
                columns: root.columns
                rowSpacing: root.tileGap
                columnSpacing: root.tileGap

                ControlTile {
                    width: root.tileWidth
                    height: root.tileHeight
                    barHeight: root.barHeight
                    glyph: ""
                    iconSource: root.networkIconSource
                    label: "wifi"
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
                    label: "bluetooth"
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
                    glyph: ""
                    iconSource: root.powerIcon
                    label: "power"
                    active: PowerMode.mode !== "balanced"
                    onActivated: root.cyclePower()
                    onSecondaryActivated: root.requestPanel("power")
                }

                ControlTile {
                    width: root.tileWidth
                    height: root.tileHeight
                    barHeight: root.barHeight
                    glyph: ""
                    iconSource: NightLight.icon
                    label: "eye protection"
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
                    label: "notifications"
                    active: Notifications.doNotDisturb
                    onActivated: Notifications.doNotDisturb = !Notifications.doNotDisturb
                    onSecondaryActivated: root.requestPanel("notifications")
                }

                ControlTile {
                    width: root.tileWidth
                    height: root.tileHeight
                    barHeight: root.barHeight
                    glyph: ""
                    iconSource: Displays.icon
                    label: "display"
                    onActivated: root.requestPanel("display")
                    onSecondaryActivated: root.requestPanel("display")
                }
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
