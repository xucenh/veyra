import QtQuick
import Quickshell.Io
import Quickshell.Networking
import qs.services

Column {
    id: root

    // Null network = add mode (manual entry, e.g. hidden network).
    property var network: null
    required property int barHeight

    signal saved
    signal cancelled
    // A saved connection was removed from this page; the panel returns to the
    // list, which drops the row on the next model update.
    signal forgotten

    readonly property bool isNew: network == null
    readonly property var settings: network && network.nmSettings.length > 0
        ? network.nmSettings[0] : null

    property string connName: network ? (network.name || "") : ""
    property bool hidden: false
    property string psk: ""
    property bool showPsk: false
    property int security: WifiSecurityType.Wpa2Psk
    property string errorText: ""

    Component.onCompleted: {
        // Manual adds are usually hidden networks; pre-check the box.
        if (isNew)
            hidden = true;
    }

    // Compact vertical rhythm: every editor row is label+control already, so
    // the big list-panel gap (0.5*barHeight) only added dead space here.
    spacing: Math.round(barHeight * 0.3)

    // Hold focus when no field wants it; Esc/h are owned by NetworkPanel's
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
                - (forgetButton.visible ? forgetButton.width + parent.spacing : 0)
            text: root.isNew ? "add network"
                : root.network && root.network.name
                ? "edit \u201c" + root.network.name + "\u201d" : "edit connection"
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.5 * Settings.fontScale)
            font.bold: true
            elide: Text.ElideRight
        }

        // Destructive action pinned top-right, away from the primary
        // save/cancel flow. Only a saved connection has something to forget;
        // a password prompt for an unknown network does not.
        ActionButton {
            id: forgetButton
            anchors.verticalCenter: parent.verticalCenter
            barHeight: root.barHeight
            label: "forget"
            danger: true
            visible: !root.isNew && !!root.network && root.network.known
            onActivated: root.forget()
        }
    }

    FieldLabel {
        width: parent.width
        barHeight: root.barHeight
        label: root.isNew ? "network name (SSID)" : "network name"
        placeholder: root.isNew ? "SSID" : "name"
        value: root.connName
        onEdited: (v) => root.connName = v
    }

    QsComboBox {
        width: parent.width
        barHeight: root.barHeight
        label: "security"
        textRole: "label"
        options: [
            { key: WifiSecurityType.Open, label: "none" },
            { key: WifiSecurityType.WpaPsk, label: "wpa" },
            { key: WifiSecurityType.Wpa2Psk, label: "wpa2" },
            { key: WifiSecurityType.Sae, label: "sae" }
        ]
        targetIndex: {
            for (let i = 0; i < options.length; i++)
                if (options[i].key === root.security)
                    return i;
            return 2;
        }
        onActivated: (i) => root.security = options[i].key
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

    Text {
        width: parent.width
        visible: root.errorText !== ""
        text: root.errorText
        color: Colors.error
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
        wrapMode: Text.WordWrap
    }

    Row {
        width: parent.width
        spacing: 10

        ActionButton {
            width: (parent.width - 10) / 2
            barHeight: root.barHeight
            label: root.isNew ? "add" : "save"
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

    // Add mode talks to NetworkManager directly (quickshell has no
    // add-connection API): `nmcli connection add` then bring it up.
    Process {
        id: addProc
        running: false
        command: ["true"]
        onExited: (code) => {
            if (code === 0) {
                upProc.command = ["nmcli", "connection", "up", root.connName.trim()];
                upProc.running = true;
            } else {
                root.errorText = "could not add network — check the name and password";
            }
        }
    }

    Process {
        id: upProc
        running: false
        command: ["true"]
        onExited: (code) => {
            if (code === 0)
                root.saved();
            else
                root.errorText = "network saved but could not connect";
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

    function addNetwork() {
        const ssid = connName.trim();
        if (ssid === "") {
            errorText = "enter a network name (SSID)";
            return;
        }
        if (security !== WifiSecurityType.Open && psk.length === 0) {
            errorText = "enter the network password";
            return;
        }
        errorText = "";
        const args = ["connection", "add", "type", "wifi",
            "con-name", ssid, "ssid", ssid,
            "wifi.hidden", hidden ? "yes" : "no"];
        if (security !== WifiSecurityType.Open) {
            args.push("wifi-sec.key-mgmt", security === WifiSecurityType.Sae ? "sae" : "wpa-psk");
            args.push("wifi-sec.psk", psk);
        }
        addProc.command = ["nmcli"].concat(args);
        addProc.running = true;
    }

    // Remove the saved connection, then hand control back to the list.
    function forget() {
        if (!root.network)
            return;
        root.network.forget();
        root.forgotten();
    }

    function commit() {
        if (isNew) {
            addNetwork();
            return;
        }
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
