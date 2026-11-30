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

    // Back gesture for every view: key events from any focused child (list
    // holder, editor input, VPN page) bubble up to this item. One place owns
    // Esc/h so the views cannot disagree.
    Keys.onEscapePressed: root.back()
    Keys.onPressed: event => {
        if (event.text === "h") {
            root.back();
            event.accepted = true;
        }
    }

    property real contentWidth: 360

    property string view: "list"
    property var editTarget: null

    // SSID of a cached-row tap waiting for a rescan. Cached rows are plain
    // snapshot data with no live network object to connect, so the tap starts
    // a scan and this remembers what to connect once the network reappears.
    property string pendingConnect: ""

    // Vim cursor over the visible list: -1 = nothing selected (l then edits
    // the connected network). Indices are the wifi rows in order, then the
    // mullvad row when it is shown.
    property int selectedIndex: -1
    readonly property bool vpnRowVisible: Mullvad.available && Mullvad.daemonUp
    readonly property int navCount: (root.listActive ? root.networkCount : 0)
        + (root.vpnRowVisible ? 1 : 0)
    readonly property bool vpnSelected: root.vpnRowVisible
        && root.navCount > 0 && root.selectedIndex === root.navCount - 1
    onNavCountChanged: root.selectedIndex = Math.min(root.selectedIndex,
        root.navCount - 1)

    readonly property int gap: 12
    readonly property int padding: 16

    readonly property int rowHeight: Math.round(barHeight * 1.05) + 2
    readonly property int maxListHeight: Math.round(barHeight * 9)

    readonly property bool listActive: NetStatus.ready
    // Live scan results first, then the last-seen cache NetStatus keeps so the
    // list survives the end of a scan. Sorted in groups: connected, then
    // saved/known, then everything else; strongest first inside a group, then
    // by name so the order is stable across refreshes.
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

        const rank = n => n.connected ? 0 : (n.known ? 1 : 2);
        // Cached entries (plain data) keep the last-seen value as `strength`.
        const strengthOf = n => n.signalStrength !== undefined
            ? n.signalStrength : (n.strength || 0);

        out.sort((a, b) => {
            const ra = rank(a);
            const rb = rank(b);
            if (ra !== rb)
                return ra - rb;
            const sa = strengthOf(a);
            const sb = strengthOf(b);
            if (sa !== sb)
                return sb - sa;
            return String(a.name || "").localeCompare(String(b.name || ""));
        });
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
    // Height follows the active view: the list column, the network editor, or
    // the mullvad page.
    readonly property var pageItem: root.view === "edit" ? editLoader.item
        : root.view === "mullvad" ? mullvadLoader.item : null
    property real contentHeight: (root.pageItem ? root.pageItem.implicitHeight : layout.implicitHeight) + root.padding * 2

    // The niri window picker takes the pointer for itself, and this panel holds
    // the pointer grab while it is up (clicks went to the panel, the picker
    // never saw them). So the pick runs with the panel CLOSED: close, start
    // `niri msg pick-window` once the surface is really gone, and reopen the
    // mullvad bypass tab when the pick finishes or is cancelled.
    property bool pickReturn: false
    property string pendingTab: ""

    function startPick(): void {
        root.pickReturn = true;
        root.pendingTab = "bypass";
        if (root.host)
            root.host.close();
        pickStart.restart();
    }

    Timer {
        id: pickStart
        interval: 220
        onTriggered: {
            Mullvad.pickWindow();
            // Refused (no niri/daemon): never leave the user with no panel.
            if (!Mullvad.picking) {
                root.pickReturn = false;
                root.view = "mullvad";
                if (root.host)
                    root.host.openPanel("network", -1);
            }
        }
    }

    Connections {
        target: Mullvad
        function onPickingChanged() {
            if (Mullvad.picking || !root.pickReturn)
                return;
            root.pickReturn = false;
            if (!root.host)
                return;
            root.view = "mullvad";
            root.host.openPanel("network", -1);
        }
    }

    // Opening the panel never refreshes the list: NetStatus keeps the results
    // of the background scan that runs when the shell starts (or when wifi is
    // turned on), so the networks are already there. ensureDiscovery() only
    // bootstraps a scan when that cache is still empty (e.g. the panel is
    // opened before the startup scan fired). The refresh button is the only
    // update path after that. Closing stops a running scan and leaves the
    // editor, so the panel always reopens on the network list.
    onActiveChanged: {
        // Mullvad status is polled only while the panel is open (one small
        // fork per 1.5 s, none at boot).
        Mullvad.active = root.active;
        if (active) {
            NetStatus.ensureNmcli();
            NetStatus.ensureDiscovery();
            root.selectedIndex = -1;
            return;
        }
        root.pendingConnect = "";
        NetStatus.stopScan();
        root.closeEditor();
        // A reopen always starts on the relay tab: the bypass tab holds a
        // focused text field, which would swallow the panel's own keys.
        if (mullvadLoader.item)
            mullvadLoader.item.tab = "relays";
    }

    function focusFirst() {
        // Zero-height holder owns the list keys; the editor / VPN page need
        // the focus themselves so their keys bubble up to root.back().
        if (root.view !== "list") {
            const page = root.pageItem;
            if (page) {
                page.forceActiveFocus();
                return;
            }
        }
        // A plain `focus: active` request is dropped while the panel surface
        // is still mapping, so grab it explicitly.
        keys.forceActiveFocus();
    }

    // Esc/h: step back one level inside this panel (editor / VPN page -> list);
    // on the list, dismiss the popup exactly like the control center does (the
    // host pops its drill-down stack, so a panel opened from the control
    // center returns there).
    function back() {
        if (root.view !== "list")
            root.closeEditor();
        else
            root.host.dismiss();
    }

    function openEditor(net) {
        editTarget = net;
        view = "edit";
        Qt.callLater(() => {
            if (root.active && root.view === "edit" && editLoader.item)
                editLoader.item.forceActiveFocus();
        });
    }

    function openMullvad() {
        view = "mullvad";
        Qt.callLater(() => {
            if (root.active && root.view === "mullvad" && mullvadLoader.item)
                mullvadLoader.item.forceActiveFocus();
        });
    }

    function closeEditor() {
        view = "list";
        editTarget = null;
        // The holder lost focus to the editor's input fields while hidden;
        // take it back once the list column is visible again.
        Qt.callLater(() => {
            if (root.active && root.view === "list")
                keys.forceActiveFocus();
        });
    }

    // ── Vim list cursor ────────────────────────────────────────────────
    function moveSelection(delta) {
        const n = root.navCount;
        if (n === 0) {
            root.selectedIndex = -1;
            return;
        }
        root.selectedIndex = Math.max(-1, Math.min(n - 1,
            root.selectedIndex + delta));
        if (root.listActive && root.selectedIndex >= 0
                && root.selectedIndex < root.networkCount)
            listView.positionViewAtIndex(root.selectedIndex, ListView.Contain);
    }

    // l: edit the selected wifi row; on the mullvad row open the VPN page.
    // With nothing selected, edit the connected network (ignore when there is
    // none). Cached rows have no live object, so the editor is skipped there.
    function activateSelection() {
        const i = root.selectedIndex;
        if (root.listActive && i >= 0 && i < root.networkCount) {
            const net = root.displayNetworks[i];
            if (net && net.stale !== true)
                root.openEditor(net);
            return;
        }
        if (root.vpnSelected) {
            root.openMullvad();
            return;
        }
        const connected = root.displayNetworks.find(n => n && n.connected === true
            && n.stale !== true);
        if (connected)
            root.openEditor(connected);
    }

    // c / Enter: connect the selected network (pairing/password flow included),
    // or connect the VPN when its row is selected. No-op on a connected row.
    function connectSelection() {
        const i = root.selectedIndex;
        if (i < 0)
            return;
        if (root.listActive && i < root.networkCount) {
            const net = root.displayNetworks[i];
            if (!net || net.connected === true)
                return;
            // Cached rows have no live object: rescan, connect on reappear.
            if (net.stale === true) {
                root.pendingConnect = net.name;
                NetStatus.startScan();
                return;
            }
            if (net.security !== WifiSecurityType.Open && !net.known)
                root.openEditor(net);
            else
                net.connect();
            return;
        }
        if (root.vpnSelected && !Mullvad.up && !Mullvad.busy)
            Mullvad.toggle();
    }

    function handleKey(event) {
        // Enter / keypad Enter = `c`: connect (or pair) the selected row.
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (!event.isAutoRepeat)
                root.connectSelection();
            event.accepted = true;
            return;
        }
        switch (event.text) {
        case "t":
            if (!NetStatus.wifiHardwareBlocked)
                NetStatus.setWifiEnabled(!Networking.wifiEnabled);
            break;
        case "a":
            if (NetStatus.nmcliAvailable)
                root.openEditor(null);
            break;
        case "r":
            if (NetStatus.ready)
                NetStatus.startScan();
            break;
        case "j":
            root.moveSelection(1);
            break;
        case "k":
            root.moveSelection(-1);
            break;
        case "l":
            root.activateSelection();
            break;
        case "c":
            root.connectSelection();
            break;
        case "v":
            root.openMullvad();
            break;
        case "h":
            root.back();
            break;
        default:
            return;
        }
        event.accepted = true;
    }

    // Resolve a cached-row tap: connect as soon as a rescan brings the network
    // back. Mirrors the live-row tap (secured + unknown asks for the password
    // through the editor first).
    function tryPendingConnect() {
        if (root.pendingConnect === "" || !NetStatus.wifiDevice)
            return;
        const want = root.pendingConnect;
        for (const n of NetStatus.wifiDevice.networks.values) {
            if (n.name !== want)
                continue;
            root.pendingConnect = "";
            if (n.security !== WifiSecurityType.Open && !n.known)
                root.openEditor(n);
            else
                n.connect();
            return;
        }
    }

    // Live networks reappearing after a rescan: check for the pending tap.
    Connections {
        target: NetStatus.wifiDevice ? NetStatus.wifiDevice.networks : null

        function onValuesChanged() {
            root.tryPendingConnect();
        }
    }

    // Scan window ended without the network showing up: drop the pending tap
    // so a later reopen cannot connect out of nowhere.
    Connections {
        target: NetStatus

        function onScanningChanged() {
            if (!NetStatus.scanning)
                root.pendingConnect = "";
        }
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
        // so list keys land here. Esc/h bubble to root.back() (the panel-level
        // handler), so the same back gesture works from every view.
        Item {
            id: keys
            width: parent.width
            height: 0
            focus: root.active
            Keys.onPressed: event => root.handleKey(event)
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
                required property int index
                barHeight: root.barHeight
                width: listView.width
                network: modelData
                stale: !!modelData && modelData.stale === true
                selected: root.listActive && index === root.selectedIndex

                onConnectRequested: {
                    // Cached (last-scan) rows have no live object: remember the
                    // SSID, rescan, and connect as soon as it reappears.
                    if (stale) {
                        root.pendingConnect = modelData.name;
                        NetStatus.startScan();
                        return;
                    }
                    if (modelData.security !== WifiSecurityType.Open && !modelData.known)
                        root.openEditor(modelData);
                    else
                        modelData.connect();
                }
                onEditRequested: root.openEditor(modelData)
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

        MullvadRow {
            width: layout.width
            barHeight: root.barHeight
            // No daemon (or no CLI) = no Mullvad surface at all.
            visible: root.vpnRowVisible
            selected: root.vpnSelected
            onOpenRequested: root.openMullvad()
            onToggleRequested: Mullvad.toggle()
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
            onForgotten: root.closeEditor()
        }
    }

    Loader {
        id: mullvadLoader
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        // Destroyed on close like the editor: the Mullvad singleton holds all
        // state, so the page re-reads it on the next open.
        active: root.view === "mullvad"
        visible: active

        // The pick flow reopens straight on the bypass tab; every other open
        // starts on the relays (see onActiveChanged).
        onLoaded: {
            if (root.pendingTab !== "") {
                item.tab = root.pendingTab;
                root.pendingTab = "";
            }
        }

        sourceComponent: MullvadPage {
            barHeight: root.barHeight
            onClosed: root.closeEditor()
            onPickRequested: root.startPick()
        }
    }
}
