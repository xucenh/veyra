import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking
import qs.services
import qs.components.Networking

// Host content inside PopupHost (not a window): activation is driven by the
// host; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    property real contentWidth: 360

    property string view: "list"
    property var editTarget: null

    readonly property int gap: 12
    readonly property int padding: 16

    readonly property int rowHeight: Math.round(barHeight * 1.05) + 2
    readonly property int maxListHeight: Math.round(barHeight * 9)

    readonly property bool listActive: NetStatus.ready
    // Live scan results first, then last-seen (stale) entries remembered by
    // NetStatus so the list survives the end of a scan.
    readonly property var displayNetworks: {
        const live = NetStatus.wifiDevice ? NetStatus.wifiDevice.networks.values : [];
        const seen = ({});
        for (const n of live)
            seen[n.name] = true;
        const out = live.slice();
        for (const s of NetStatus.savedNetworks) {
            if (s && s.name && !seen[s.name])
                out.push(s);
        }
        return out;
    }
    readonly property int networkCount: displayNetworks.length
    readonly property int listHeight: {
        if (!listActive || networkCount === 0)
            return 0;
        return Math.min(networkCount * rowHeight, maxListHeight);
    }

    // Height adapts to content, capped by maxListHeight (list scrolls past it).
    // PopupBase animates the shell height, so list/editor swaps ease in.
    property real contentHeight: (root.view === "edit" && editLoader.item ? editLoader.item.implicitHeight : layout.implicitHeight) + root.padding * 2

    // No scan here: discovery starts only when wifi is turned on
    // (NetStatus consumes scanOnReady) or via the manual refresh button.
    // Opening the panel just lists live + remembered networks. Also leave the
    // editor on close so the panel always reopens on the network list.
    onActiveChanged: {
        if (!active) {
            NetStatus.stopScan();
            root.closeEditor();
        }
    }

    function focusFirst() {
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

        // Focus holder (no input field here): gives the window a focus target
        // so Esc reaches us and closes the host.
        Item {
            width: parent.width
            height: 0
            focus: root.active
            Keys.onEscapePressed: root.host.close()
        }

        RowLayout {
            width: layout.width
            spacing: 8

            // Fixed height so swapping refresh glyph for spinner never resizes
            // the header.
            Layout.preferredHeight: Math.round(root.barHeight * 1.3)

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
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.46 * Settings.fontScale)
                font.bold: true
                elide: Text.ElideRight
            }

            // Manual add (hidden network / join by name). Needs nmcli —
            // quickshell has no add-connection API — so hidden until the
            // one-time availability check in NetStatus passes.
            IconButton {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f067}"
                visible: NetStatus.nmcliAvailable
                onActivated: root.openEditor(null)
            }

            IconButton {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f0450}"
                visible: !NetStatus.scanning
                enabled: NetStatus.ready
                onActivated: NetStatus.startScan()
            }

            Spinner {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                visible: NetStatus.scanning
            }

            ToggleSwitch {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                checked: Networking.wifiEnabled
                enabled: !NetStatus.wifiHardwareBlocked
                onToggled: NetStatus.setWifiEnabled(checked)
            }
        }

        Text {
            visible: NetStatus.wifiHardwareBlocked || !Networking.wifiEnabled
            width: layout.width
            text: NetStatus.wifiHardwareBlocked ? "wireless hardware is disabled" : "turn on wifi to see nearby networks"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
            wrapMode: Text.WordWrap
        }

        Text {
            visible: NetStatus.wiredConnected
            width: layout.width
            text: "ethernet connected"
            color: Colors.primary
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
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

            // ScriptModel (not the raw array) so only added/removed delegates
            // are created/destroyed — that lets the add/remove/displaced
            // transitions run instead of the whole list snapping.
            // Gated on active: closing drops the model, which destroys the
            // row delegates. savedNetworks (capped plain data) stays so the
            // reopened list still shows last-seen entries before a rescan.
            model: root.active ? networkModel : null

            ScriptModel {
                id: networkModel
                values: root.displayNetworks
            }

            add: Settings.animationsEnabled ? addTrans : null
            remove: Settings.animationsEnabled ? removeTrans : null
            displaced: Settings.animationsEnabled ? displacedTrans : null

            Transition {
                id: addTrans
                NumberAnimation {
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: 220
                    easing.type: Easing.OutCubic
                }
            }
            Transition {
                id: removeTrans
                NumberAnimation {
                    property: "opacity"
                    to: 0
                    duration: 180
                    easing.type: Easing.OutCubic
                }
            }
            Transition {
                id: displacedTrans
                NumberAnimation {
                    property: "y"
                    duration: 220
                    easing.type: Easing.OutCubic
                }
            }

            delegate: NetworkRow {
                required property var modelData
                barHeight: root.barHeight
                width: listView.width
                network: modelData
                stale: !!modelData && modelData.stale === true

                onConnectRequested: {
                    // Remembered (stale) rows have no live object: re-scan to
                    // bring them back, then tap again to connect.
                    if (stale) {
                        NetStatus.startScan();
                        return;
                    }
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
            text: NetStatus.scanning ? "searching for networks\u2026" : "no networks found"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
        }
    }

    Loader {
        id: editLoader
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        // editTarget is null in add mode (manual network); the editor tells
        // the modes apart itself.
        active: root.view === "edit"
        visible: active

        sourceComponent: NetworkEditor {
            barHeight: root.barHeight
            network: root.editTarget
            onSaved: root.closeEditor()
            onCancelled: root.closeEditor()
        }
    }
}
