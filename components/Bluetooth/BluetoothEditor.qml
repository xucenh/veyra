import QtQuick
import qs.services
import qs.components.Networking

// Per-device editor: aliased name, trust/wake/block policy, forget. Mirrors
// NetworkEditor's shape (back header, fields, save/cancel) so the two panels
// feel the same. All writes are direct DBus property writes on commit.
Column {
    id: root

    required property var device
    required property int barHeight

    signal saved
    signal cancelled
    signal forgetRequested

    property string alias: device ? (device.name || "") : ""
    property bool trusted: device ? device.trusted : false
    property bool wakeAllowed: device ? device.wakeAllowed : false
    property bool blocked: device ? device.blocked : false

    // Match NetworkEditor's compact rhythm (see there): label+control rows
    // carry their own spacing, so the 0.5*barHeight list gap is wasted here.
    spacing: Math.round(barHeight * 0.3)

    // Hold focus when no field wants it; Esc/h are owned by BluetoothPanel's
    // root back handler and bubble up from here (and from focused fields).
    focus: true

    Row {
        width: parent.width
        spacing: 10

        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            barHeight: root.barHeight
            glyph: "\u{f0141}"
            onActivated: root.cancelled()
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x
            text: root.device && (root.device.name || root.device.deviceName)
                ? "\u201c" + (root.device.name || root.device.deviceName) + "\u201d"
                : "device"
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.5 * Settings.fontScale)
            font.bold: true
            elide: Text.ElideRight
        }
    }

    Text {
        width: parent.width
        text: root.device ? root.device.address : ""
      color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
    }

    FieldLabel {
        width: parent.width
        barHeight: root.barHeight
        label: "name"
        placeholder: root.device ? (root.device.deviceName || "device name") : "device name"
        value: root.alias
        onEdited: (v) => root.alias = v
    }

    CheckRow {
        width: parent.width
        barHeight: root.barHeight
        label: "trusted (auto-reconnect)"
        checked: root.trusted
        onToggled: root.trusted = !root.trusted
    }

    CheckRow {
        width: parent.width
        barHeight: root.barHeight
        label: "allow wake from suspend"
        checked: root.wakeAllowed
        onToggled: root.wakeAllowed = !root.wakeAllowed
    }

    CheckRow {
        width: parent.width
        barHeight: root.barHeight
        label: "blocked (reject connections)"
        checked: root.blocked
        onToggled: root.blocked = !root.blocked
    }

    Row {
        width: parent.width
        spacing: 10

        ActionButton {
            width: (parent.width - 10) / 2
            barHeight: root.barHeight
            label: "save"
            accent: true
            onActivated: root.commit()
        }

        ActionButton {
            width: (parent.width - 10) / 2
            barHeight: root.barHeight
            label: "forget"
            onActivated: root.forgetRequested()
        }
    }

    function commit() {
        if (!device)
            return;
        // An empty alias falls back to the device-provided name (API contract).
        if (alias !== (device.deviceName || ""))
            device.name = alias;
        device.trusted = trusted;
        device.wakeAllowed = wakeAllowed;
        device.blocked = blocked;
        root.saved();
    }
}
