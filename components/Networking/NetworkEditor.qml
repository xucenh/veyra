import QtQuick
import Quickshell.Networking
import qs.services

Column {
    id: root

    required property var network
    required property int barHeight

    signal saved
    signal cancelled

    readonly property var settings: network && network.nmSettings.length > 0
        ? network.nmSettings[0] : null

    property string connName: network ? (network.name || "") : ""
    property bool hidden: false
    property string psk: ""
    property bool showPsk: false
    property int security: WifiSecurityType.Wpa2Psk

    spacing: Math.round(barHeight * 0.5)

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
            width: parent.width - y
            text: root.network && root.network.name
                ? "edit \u201c" + root.network.name + "\u201d" : "edit connection"
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.5)
            font.bold: true
            elide: Text.ElideRight
        }
    }

    FieldLabel {
        width: parent.width
        barHeight: root.barHeight
        label: "network name"
        placeholder: "name"
        value: root.connName
        onEdited: (v) => root.connName = v
    }

    SecurityPicker {
        width: parent.width
        barHeight: root.barHeight
        label: "security"
        value: root.security
        onPicked: (v) => root.security = v
    }

    FieldLabel {
        width: parent.width
        visible: root.security !== WifiSecurityType.Open
        barHeight: root.barHeight
        label: "password"
        placeholder: "enter network password"
        value: root.psk
        masked: !root.showPsk
        trailingGlyph: root.showPsk ? "\u{f0209}" : "\u{f0208}"
        onTrailingActivated: root.showPsk = !root.showPsk
        onEdited: (v) => root.psk = v
    }

    CheckRow {
        width: parent.width
        barHeight: root.barHeight
        label: "hidden network"
        checked: root.hidden
        onToggled: root.hidden = !root.hidden
    }

    Item { width: 1; height: Math.round(root.barHeight * 0.1) }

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
            label: "cancel"
            onActivated: root.cancelled()
        }
    }

    function securityKey(): string {
        if (security === WifiSecurityType.Open)
            return "none";
        if (security === WifiSecurityType.Sae)
            return "sae";
        if (security === WifiSecurityType.WpaPsk)
            return "wpa";
        return "wpa-psk";
    }

    function commit() {
        if (!network)
            return;
        const key = securityKey();
        const conn = {
            "connection": {
                "id": connName,
                "type": "802-11-wireless",
                "autoconnect": true
            },
            "802-11-wireless": {
                "hidden": hidden,
                "security": key
            }
        };
        if (key !== "none" && psk.length > 0) {
            conn["802-11-wireless-security"] = {
                "key-mgmt": key === "sae" ? "sae" : "wpa-psk",
                "psk": psk
            };
        }

        if (settings) {
            settings.write(conn);
        } else {
            network.connectWithPsk(psk);
        }
        root.saved();
    }
}
