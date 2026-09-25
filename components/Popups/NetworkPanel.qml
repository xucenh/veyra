import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking
import qs.services
import qs.components.Networking

PopupBase {
    id: root

    contentWidth: 360

    property string view: "list"
    property var editTarget: null

    readonly property int gap: 12
    readonly property int padding: 16

    readonly property int rowHeight: Math.round(barHeight * 1.05) + 2
    readonly property int maxListHeight: Math.round(barHeight * 9)

    readonly property bool listActive: Networking.wifiEnabled
        && !NetStatus.wifiHardwareBlocked && !!NetStatus.wifiDevice
    readonly property int networkCount: NetStatus.wifiDevice
        ? NetStatus.wifiDevice.networks.values.length : 0
    readonly property int listHeight: {
        if (!listActive || networkCount === 0)
            return 0;
        return Math.min(networkCount * rowHeight, maxListHeight);
    }

    // Height adapts to content, capped by maxListHeight (list scrolls past it).
    contentHeight: (root.view === "edit" && editLoader.item
                    ? editLoader.item.implicitHeight
                    : layout.implicitHeight) + root.padding * 2

    // Scan only while the panel is open; also leave the editor on close so the
    // panel always reopens on the network list.
    onIsOpenChanged: {
        if (NetStatus.wifiDevice)
            NetStatus.wifiDevice.scannerEnabled = isOpen;
        if (!isOpen)
            root.closeEditor();
    }

    function refresh() {
        if (!NetStatus.wifiDevice)
            return;
        NetStatus.wifiDevice.scannerEnabled = false;
        Qt.callLater(() => {
            if (NetStatus.wifiDevice)
                NetStatus.wifiDevice.scannerEnabled = true;
        });
    }

    function openEditor(net) {
        editTarget = net;
        view = "edit";
    }

    function closeEditor() {
        view = "list";
        editTarget = null;
    }

    Column {
        id: layout
        visible: root.view === "list"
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
                    if (NetStatus.wifiHardwareBlocked)
                        return "wifi blocked (hardware)";
                    if (!Networking.wifiEnabled)
                        return "wifi off";
                    return "networks";
                }
                color: Colors.on_surface
                font.pixelSize: Math.round(root.barHeight * 0.46)
                font.bold: true
                elide: Text.ElideRight
            }

            IconButton {
                id: refreshBtn
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f0450}"
                onActivated: root.refresh()
            }

            ToggleSwitch {
                id: powerToggle
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                checked: Networking.wifiEnabled
                enabled: !NetStatus.wifiHardwareBlocked
                onToggled: Networking.wifiEnabled = checked
            }
        }

        Text {
            visible: NetStatus.wifiHardwareBlocked || !Networking.wifiEnabled
            width: layout.width
            text: NetStatus.wifiHardwareBlocked
                ? "wireless hardware is disabled"
                : "turn on wifi to see nearby networks"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.34)
            wrapMode: Text.WordWrap
        }

        Text {
            visible: NetStatus.wiredConnected
            width: layout.width
            text: "ethernet connected"
            color: Colors.primary
            font.pixelSize: Math.round(root.barHeight * 0.34)
        }

        ListView {
            id: listView
            visible: root.listActive && root.networkCount > 0
            width: layout.width
            height: root.listHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            spacing: 2
            model: NetStatus.wifiDevice ? NetStatus.wifiDevice.networks.values : []

            delegate: NetworkRow {
                required property var modelData
                barHeight: root.barHeight
                width: listView.width
                network: modelData

                onConnectRequested: {
                    if (modelData.security !== WifiSecurityType.Open && !modelData.known)
                        root.openEditor(modelData);
                    else
                        modelData.connect();
                }
                onReconnectRequested: {
                    modelData.disconnect();
                    Qt.callLater(() => modelData.connect());
                }
                onEditRequested: root.openEditor(modelData)
                onForgetRequested: modelData.forget()
            }
        }

        Text {
            visible: root.listActive && root.networkCount === 0
            width: layout.width
            text: "no networks found"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.34)
        }
    }

    Loader {
        id: editLoader
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        active: root.view === "edit" && root.editTarget !== null
        visible: active

        sourceComponent: NetworkEditor {
            barHeight: root.barHeight
            network: root.editTarget
            onSaved: root.closeEditor()
            onCancelled: root.closeEditor()
        }
    }
}
