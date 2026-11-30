import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import qs.services
import qs.components.Networking
import qs.components.Bluetooth

// Host content inside PopupHost (not a window): activation is driven by the
// host; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    // Back gesture for every view: key events from any focused child (list
    // holder, editor input) bubble up to this item. Matches NetworkPanel.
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

    // Vim cursor over the device list: -1 = nothing selected (l then edits the
    // first connected device). Mirrors NetworkPanel.
    property int selectedIndex: -1
    readonly property int navCount: BluetoothStatus.ready ? root.deviceCount : 0
    onNavCountChanged: root.selectedIndex = Math.min(root.selectedIndex,
        root.navCount - 1)

    readonly property int gap: 12
    readonly property int padding: 16

    readonly property int rowHeight: Math.round(barHeight * 1.05) + 2
    readonly property int maxListHeight: Math.round(barHeight * 9)
    readonly property int deviceCount: BluetoothStatus.knownCount
    readonly property int listHeight: {
        if (!BluetoothStatus.ready || deviceCount === 0)
            return 0;
        return Math.min(deviceCount * rowHeight, maxListHeight);
    }

    property real contentHeight: (root.view === "edit" && editLoader.item
                    ? editLoader.item.implicitHeight
                    : layout.implicitHeight) + root.padding * 2

    // No scan here: discovery starts only when bluetooth is enabled
    // (BluetoothStatus consumes scanOnReady on power-on) or via the manual
    // refresh button. Opening the panel just lists known devices.
    onActiveChanged: {
        if (!active) {
            BluetoothStatus.stopScan();
            root.closeEditor();
            return;
        }
        root.selectedIndex = -1;
    }

    function focusFirst() {
        // Zero-height holder owns the list keys; the editor needs the focus
        // itself so its keys bubble up to root.back().
        if (root.view !== "list" && editLoader.item) {
            editLoader.item.forceActiveFocus();
            return;
        }
        keys.forceActiveFocus();
    }

    // Esc/h: step back one level inside this panel (editor -> list); on the
    // list, dismiss the popup like the control center does (the host pops its
    // drill-down stack).
    function back() {
        if (root.view !== "list")
            root.closeEditor();
        else
            root.host.dismiss();
    }

    function openEditor(device) {
        root.editTarget = device;
        root.view = "edit";
        Qt.callLater(() => {
            if (root.active && root.view === "edit" && editLoader.item)
                editLoader.item.forceActiveFocus();
        });
    }

    function closeEditor() {
        root.view = "list";
        root.editTarget = null;
        // The holder lost focus to the editor's fields while hidden; take it
        // back once the list column is visible again.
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
        if (root.selectedIndex >= 0)
            listView.positionViewAtIndex(root.selectedIndex, ListView.Contain);
    }

    // l: edit the selected device; with nothing selected, edit the connected
    // device (ignore when there is none).
    function activateSelection() {
        const i = root.selectedIndex;
        if (i >= 0 && i < root.deviceCount) {
            const d = BluetoothStatus.sortedDevices[i];
            if (d)
                root.openEditor(d);
            return;
        }
        const connected = BluetoothStatus.sortedDevices.find(d => d
            && d.state === BluetoothDeviceState.Connected);
        if (connected)
            root.openEditor(connected);
    }

    // c / Enter: connect/pair the selected device. No-op on connected,
    // in-flight or absent rows (activate() already refuses blocked devices).
    function connectSelection() {
        const i = root.selectedIndex;
        if (i < 0 || i >= root.deviceCount)
            return;
        const d = BluetoothStatus.sortedDevices[i];
        if (!d || d.state === BluetoothDeviceState.Connected || d.pairing)
            return;
        BluetoothStatus.activate(d);
    }

    function handleKey(event) {
        // Enter / keypad Enter = `c`: connect (or pair) the selected device.
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (!event.isAutoRepeat)
                root.connectSelection();
            event.accepted = true;
            return;
        }
        switch (event.text) {
        case "t":
            if (BluetoothStatus.hasAdapter && !BluetoothStatus.blocked)
                BluetoothStatus.setEnabled(!BluetoothStatus.enabled);
            break;
        case "r":
            if (BluetoothStatus.ready)
                BluetoothStatus.startScan();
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
        case "h":
            root.back();
            break;
        default:
            return;
        }
        event.accepted = true;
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
        // so list keys land here. Esc/h bubble to root.back().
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

            // Fixed height so swapping the refresh glyph for the spinner (or the
            // discoverable button appearing) never changes the header size.
            Layout.preferredHeight: Math.round(root.barHeight * 1.3)

            Text {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: {
                    if (!BluetoothStatus.hasAdapter)
                        return "no adapter";
                    if (BluetoothStatus.blocked)
                        return "bluetooth blocked";
                    if (!BluetoothStatus.enabled)
                        return "bluetooth off";
                    return "devices";
                }
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.46 * Settings.fontScale)
                font.bold: true
                elide: Text.ElideRight
            }

            // Swap the refresh glyph for a spinner while discovery runs so the
            // button cannot be pressed again mid-scan. The spinner is
            // non-interactive, so clicking it does nothing.
            IconButton {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f0450}"
                visible: !BluetoothStatus.scanning
                enabled: BluetoothStatus.ready
                onActivated: BluetoothStatus.startScan()
            }

            Spinner {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                visible: BluetoothStatus.scanning
            }

            // Make the adapter discoverable by others for a bounded window.
            // Same box size as the refresh button.
            IconButton {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                visible: BluetoothStatus.ready
                enabled: BluetoothStatus.ready
                glyph: "\u{ea70}"
                tint: BluetoothStatus.adapter && BluetoothStatus.adapter.discoverable
                    ? Colors.primary : Colors.on_surface_variant
                onActivated: {
                    if (!BluetoothStatus.adapter)
                        return;
                    const a = BluetoothStatus.adapter;
                    if (a.discoverable) {
                        a.discoverable = false;
                    } else {
                        a.discoverableTimeout = 120;
                        a.discoverable = true;
                    }
                }
            }

            ToggleSwitch {
                Layout.alignment: Qt.AlignVCenter
                barHeight: root.barHeight
                checked: BluetoothStatus.enabled
                enabled: BluetoothStatus.hasAdapter && !BluetoothStatus.blocked
                onToggled: BluetoothStatus.setEnabled(checked)
            }
        }

        Text {
            visible: !BluetoothStatus.enabled
            width: layout.width
            text: !BluetoothStatus.hasAdapter
                ? "no bluetooth adapter detected"
                : BluetoothStatus.blocked
                    ? "bluetooth hardware is blocked (rfkill)"
                    : "turn on bluetooth to see nearby devices"
          color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
            wrapMode: Text.WordWrap
        }

        ListView {
            id: listView
            visible: BluetoothStatus.ready && root.deviceCount > 0
            width: layout.width
            height: root.listHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            spacing: 2

            // ScriptModel (not the raw array) so only added/removed delegates
            // are created/destroyed — that lets the add/remove/displaced
            // transitions actually run instead of the whole list snapping.
            // Gated on active: closing drops the model, which destroys the
            // row delegates; reopen rebuilds them from sortedDevices.
            model: root.active ? deviceModel : null

            ScriptModel {
                id: deviceModel
                values: BluetoothStatus.sortedDevices
            }

            add: Settings.animationsEnabled ? addTrans : null
            remove: Settings.animationsEnabled ? removeTrans : null
            displaced: Settings.animationsEnabled ? displacedTrans : null

            Transition {
                id: addTrans
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 220; easing.type: Easing.OutCubic }
            }
            Transition {
                id: removeTrans
                NumberAnimation { property: "opacity"; to: 0; duration: 180; easing.type: Easing.OutCubic }
            }
            Transition {
                id: displacedTrans
                NumberAnimation { property: "y"; duration: 220; easing.type: Easing.OutCubic }
            }

            delegate: BluetoothRow {
                required property var modelData
                required property int index
                barHeight: root.barHeight
                width: listView.width
                device: modelData
                selected: BluetoothStatus.ready && index === root.selectedIndex

                onConnectRequested: BluetoothStatus.activate(modelData)
                onDisconnectRequested: modelData.disconnect()
                onCancelRequested: modelData.cancelPair()
                onEditRequested: root.openEditor(modelData)
            }
        }

        Text {
            visible: BluetoothStatus.ready && root.deviceCount === 0
            width: layout.width
            text: BluetoothStatus.scanning ? "searching for devices\u2026" : "no devices found"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
        }

        // Below the list so, when discovery toggles, the panel grows downward and
        // `shell.clip` reveals this from the bottom up at the same 260ms pace —
        // instead of popping in between the header and the list.
        Text {
            visible: BluetoothStatus.ready && BluetoothStatus.adapter
                && BluetoothStatus.adapter.discoverable
            width: layout.width
            text: "discoverable as \u201c"
                + (BluetoothStatus.adapter ? BluetoothStatus.adapter.name : "")
                + "\u201d"
            color: Colors.primary
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            elide: Text.ElideRight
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

        sourceComponent: BluetoothEditor {
            barHeight: root.barHeight
            device: root.editTarget
            onSaved: root.closeEditor()
            onCancelled: root.closeEditor()
            onForgetRequested: {
                if (root.editTarget)
                    root.editTarget.forget();
                root.closeEditor();
            }
        }
    }
}
