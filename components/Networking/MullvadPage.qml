import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components.Networking

// Mullvad page inside the network panel. Owns no state: everything comes from
// the Mullvad singleton, which talks to the daemon through the CLI.
Column {
    id: root

    required property int barHeight

    signal closed
    // "pick a window" from the bypass tab: the panel closes, picks, reopens.
    signal pickRequested

    // "relays" (location + protocol) or "bypass" (split tunneling). Only the
    // header is shared; everything else belongs to one tab.
    property string tab: "relays"

    readonly property int gap: Math.round(barHeight * 0.34)

    spacing: root.gap

    RowLayout {
        width: parent.width
        spacing: 8

        IconButton {
            Layout.alignment: Qt.AlignVCenter
            barHeight: root.barHeight
            glyph: "\u{f0141}"
            onActivated: root.closed()
        }

        Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            text: "mullvad vpn"
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.5 * Settings.fontScale)
            font.bold: true
            elide: Text.ElideRight
        }

        Spinner {
            Layout.alignment: Qt.AlignVCenter
            visible: Mullvad.busy
            barHeight: root.barHeight
            tint: Colors.tertiary
        }

        ActionButton {
            Layout.alignment: Qt.AlignVCenter
            visible: !Mullvad.busy
            barHeight: root.barHeight
            label: Mullvad.up ? "disconnect" : "connect"
            accent: Mullvad.connected
            onActivated: Mullvad.toggle()
        }
    }

    Row {
        width: parent.width
        spacing: 6

        ActionButton {
            barHeight: root.barHeight
            label: "relays"
            accent: root.tab === "relays"
            onActivated: root.tab = "relays"
        }

        ActionButton {
            barHeight: root.barHeight
            label: "bypass"
            accent: root.tab === "bypass"
            onActivated: root.tab = "bypass"
        }
    }

    Column {
        width: parent.width
        visible: root.tab === "relays"
        spacing: 1

        Text {
            width: parent.width
            text: Mullvad.stateLabel
            color: Mullvad.connected ? Colors.primary
                : Mullvad.state === "blocked" || Mullvad.state === "error"
                    ? Colors.error : Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
            font.bold: Mullvad.connected
            elide: Text.ElideRight
        }

        Text {
            width: parent.width
            visible: Mullvad.connected || Mullvad.busy
            text: {
                let out = Mullvad.relay;
                if (Mullvad.visibleLocation !== "")
                    out += (out !== "" ? " \u00b7 " : "") + Mullvad.visibleLocation;
                return out;
            }
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            elide: Text.ElideRight
        }
    }

    QsComboBox {
        width: parent.width
        visible: root.tab === "relays"
        barHeight: root.barHeight
        label: "protocol"
        options: Mullvad.modeOptions
        fallbackText: Mullvad.mode === "" ? "loading\u2026" : Mullvad.mode
        targetIndex: Mullvad.modeOptions.indexOf(Mullvad.mode)
        onActivated: (i) => Mullvad.setMode(Mullvad.modeOptions[i])
    }

    Row {
        width: parent.width
        visible: root.tab === "relays"
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - refresh.width - 8
            text: "location \u00b7 " + Mullvad.locationLabel
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
            elide: Text.ElideRight
        }

        IconButton {
            id: refresh
            anchors.verticalCenter: parent.verticalCenter
            visible: !Mullvad.relaysBusy
            barHeight: root.barHeight
            sizeFactor: 1.1
            glyph: "\u{f0450}"
            onActivated: Mullvad.loadRelays(true)
        }

        Spinner {
            anchors.verticalCenter: parent.verticalCenter
            visible: Mullvad.relaysBusy
            barHeight: root.barHeight
            sizeFactor: 1.1
        }
    }

    RelayTree {
        width: parent.width
        visible: root.tab === "relays"
            && (Mullvad.modeFeature === "" || Mullvad.featuresLoaded)
        barHeight: root.barHeight
        relays: Mullvad.filteredRelays
        country: Mullvad.country
        city: Mullvad.city
        host: Mullvad.host
        onPicked: (cc, ci, host) => Mullvad.setLocation(cc, ci, host)
    }

    Text {
        width: parent.width
        visible: root.tab === "relays" && Mullvad.modeFeature !== "" && Mullvad.featuresLoaded
        text: "only relays that support " + Mullvad.modeFeature
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
        opacity: 0.7
    }

    Text {
        width: parent.width
        visible: root.tab === "relays" && !Mullvad.relaysLoaded && !Mullvad.relaysBusy
        text: "relay list unavailable"
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
    }

    Text {
        width: parent.width
        visible: root.tab === "relays" && Mullvad.error !== ""
        text: Mullvad.error
        color: Colors.error
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
        wrapMode: Text.WordWrap
    }

    BypassPage {
        width: parent.width
        visible: root.tab === "bypass"
        barHeight: root.barHeight
        onPickRequested: root.pickRequested()
    }
}
