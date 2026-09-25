import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import qs.services
import qs.components.Networking
import qs.components.Bluetooth

PopupBase {
    id: root

    contentWidth: 360

    readonly property int gap: 12
    readonly property int padding: 16

    readonly property int rowHeight: Math.round(barHeight * 1.05) + 2
    readonly property int maxListHeight: Math.round(barHeight * 9)

    readonly property bool active: BluetoothStatus.enabled
    readonly property int deviceCount: BluetoothStatus.knownDevices.length
    readonly property int listHeight: {
        if (!active || deviceCount === 0)
            return 0;
        return Math.min(deviceCount * rowHeight, maxListHeight);
    }

    contentHeight: layout.implicitHeight + root.padding * 2

    // Discover only while the panel is open AND the adapter is on. Setting
    // `discovering` on a powered-off adapter logs "Resource Not Ready".
    onIsOpenChanged: {
        if (BluetoothStatus.adapter && BluetoothStatus.enabled && !BluetoothStatus.blocked)
            BluetoothStatus.adapter.discovering = isOpen;
    }

    function refresh() {
        if (!BluetoothStatus.adapter || !BluetoothStatus.enabled || BluetoothStatus.blocked)
            return;
        BluetoothStatus.adapter.discovering = false;
        Qt.callLater(() => {
            if (BluetoothStatus.adapter && BluetoothStatus.enabled && !BluetoothStatus.blocked)
                BluetoothStatus.adapter.discovering = true;
        });
    }

    // When the adapter is switched on while the panel is open, begin discovering.
    Connections {
        target: BluetoothStatus.adapter
        function onEnabledChanged() {
            if (root.isOpen && BluetoothStatus.enabled && !BluetoothStatus.blocked)
                BluetoothStatus.adapter.discovering = true;
            else if (!BluetoothStatus.enabled)
                BluetoothStatus.adapter.discovering = false;
        }
    }

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap
        height: Math.max(implicitHeight, 0)

        RowLayout {
            width: layout.width
            spacing: 8

            Text {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: {
                    if (BluetoothStatus.blocked)
                        return "bluetooth blocked";
                    if (!BluetoothStatus.enabled)
                        return "bluetooth off";
                    return "devices";
                }
                color: Colors.on_surface
                font.pixelSize: Math.round(root.barHeight * 0.46)
                font.bold: true
                elide: Text.ElideRight
            }

            IconButton {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f0450}"
                onActivated: root.refresh()
            }

            ToggleSwitch {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                checked: BluetoothStatus.enabled
                enabled: !BluetoothStatus.blocked
                onToggled: {
                    if (BluetoothStatus.adapter)
                        BluetoothStatus.adapter.enabled = checked;
                }
            }
        }

        Text {
            visible: !BluetoothStatus.enabled
            width: layout.width
            text: BluetoothStatus.blocked
                ? "bluetooth hardware is blocked"
                : "turn on bluetooth to see nearby devices"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.34)
            wrapMode: Text.WordWrap
        }

        ListView {
            id: listView
            visible: root.active && root.deviceCount > 0
            width: layout.width
            height: root.listHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            spacing: 2
            model: BluetoothStatus.knownDevices

            delegate: BluetoothRow {
                required property var modelData
                barHeight: root.barHeight
                width: listView.width
                device: modelData

                onConnectRequested: modelData.connect()
                onDisconnectRequested: modelData.disconnect()
                onForgetRequested: modelData.forget()
            }
        }

        Text {
            visible: root.active && root.deviceCount === 0
            width: layout.width
            text: "no devices found"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.34)
        }
    }
}
