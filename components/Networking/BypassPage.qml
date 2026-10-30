import QtQuick
import Quickshell
import qs.services
import qs.components.Popups

// Mullvad split tunneling page. Two different things live here on purpose:
//
//   * "bypassing now" — the daemon's LIVE exclusion list (per PID, gone when the
//     process exits), read back with `mullvad split-tunnel list`.
//   * app rules — persistent ids in Settings.mullvadBypass. The daemon cannot
//     store a rule, so these are applied by the launcher, which prefixes the
//     entry's Exec with `mullvad-exclude`.
//
// Bounded height like the relay tree: past `maxRows` the lists scroll, because
// the panel height follows the page and must not fill the screen.
Column {
    id: root

    required property int barHeight

    readonly property int gap: Math.round(barHeight * 0.3)
    readonly property int rowH: Math.round(barHeight * 0.86)
    readonly property int maxRows: 6
    readonly property int excludedRows: 3

    property string query: ""

    // Desktop-entry index (Quickshell's own, already watched for new apps).
    readonly property var apps: DesktopEntries.applications.values

    readonly property var matches: {
        const q = root.query.trim().toLowerCase();
        const out = [];
        for (const e of root.apps) {
            if (!e || !e.id)
                continue;
            const name = String(e.name || e.id);
            if (q !== "" && name.toLowerCase().indexOf(q) < 0
                    && String(e.id).toLowerCase().indexOf(q) < 0)
                continue;
            out.push({ id: e.id, name: name, icon: e.icon || "" });
        }
        out.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
        return out.slice(0, 60);
    }

    readonly property var excludedRowsModel: Mullvad.excluded

    spacing: root.gap

    signal pickRequested()

    Component.onCompleted: Mullvad.refreshExcluded()
    onVisibleChanged: {
        if (root.visible)
            Mullvad.refreshExcluded();
    }

    // niri: the picker needs the pointer for itself and this panel holds the
    // grab, so the panel closes, the user clicks a window, the panel reopens
    // (see NetworkPanel.startPick). Only the request is raised here.
    Row {
        width: parent.width
        height: visible ? implicitHeight : 0
        spacing: 8
        visible: Session.isNiri && Mullvad.available

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - pick.width - 8
            text: "bypass a running window"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
            elide: Text.ElideRight
        }

        IconButton {
            id: pick
            anchors.verticalCenter: parent.verticalCenter
            barHeight: root.barHeight
            sizeFactor: 1.1
            glyph: "\udb81\udcfe"
            onActivated: root.pickRequested()
        }
    }

    // ── live exclusions ──
    Row {
        width: parent.width
        height: visible ? implicitHeight : 0
        spacing: 8
        visible: Mullvad.excluded.length > 0

        Text {
            id: bGlyph
            anchors.verticalCenter: parent.verticalCenter
            text: "\udb80\udcfb"
            color: Colors.tertiary
            font.family: Fonts.icons
            font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.iconScale * Settings.fontScale)
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - bGlyph.width - clearButton.width - 16
            text: "bypassing now \u00b7 " + Mullvad.excluded.length
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
            elide: Text.ElideRight
        }

        ActionButton {
            id: clearButton
            anchors.verticalCenter: parent.verticalCenter
            barHeight: root.barHeight
            label: "clear all"
            onActivated: Mullvad.clearExcluded()
        }
    }

    ListView {
        width: parent.width
        visible: Mullvad.excluded.length > 0
        height: Math.min(Mullvad.excluded.length, root.excludedRows) * root.rowH
        boundsBehavior: Flickable.StopAtBounds
        spacing: 1
        clip: true
        model: excludedModel
        interactive: contentHeight > height

        ScriptModel {
            id: excludedModel
            values: root.excludedRowsModel
        }

        delegate: Rectangle {
            id: exRow
            required property var modelData

            width: ListView.view ? ListView.view.width : 0
            height: root.rowH
            radius: Radii.pill(height)
            color: "transparent"

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.right: removeButton.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: exRow.modelData.name + "  \u00b7  " + exRow.modelData.pid
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                elide: Text.ElideRight
            }

            IconButton {
                id: removeButton
                anchors.right: parent.right
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                glyph: "\u{f00d}"
                onActivated: Mullvad.unexcludePid(exRow.modelData.pid)
            }
        }
    }

    SearchField {
        id: field
        width: parent.width
        barHeight: root.barHeight
        // Focus only while the bypass tab is visible: a SearchField whose
        // TextInput has focus steals the keyboard from the relay tab.
        active: root.visible
        idlePlaceholder: "search applications to bypass\u2026"
        activePlaceholder: "search applications to bypass\u2026"
        countText: Settings.mullvadBypass.length + " bypassing"
        onEdited: q => root.query = q
        onVisibleChanged: {
            if (root.visible)
                Qt.callLater(() => field.focusInput());
        }
    }

    ListView {
        width: parent.width
        height: Math.min(root.matches.length, root.maxRows) * root.rowH
        boundsBehavior: Flickable.StopAtBounds
        spacing: 1
        clip: true
        model: appModel
        interactive: contentHeight > height

        ScriptModel {
            id: appModel
            values: root.matches
        }

        delegate: Rectangle {
            id: appRow
            required property var modelData

            readonly property bool on: Settings.mullvadBypass.indexOf(appRow.modelData.id) !== -1

            width: ListView.view ? ListView.view.width : 0
            height: root.rowH
            radius: Radii.pill(height)
            color: rowHover.containsMouse ? Colors.surface_container_high : "transparent"

            MouseArea {
                id: rowHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Settings.mullvadBypassSet(appRow.modelData.id, !appRow.on)
            }

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.right: tick.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: appRow.modelData.name
                color: appRow.on ? Colors.primary : Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                elide: Text.ElideRight
            }

            Text {
                id: tick
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                visible: appRow.on
                text: "\u{f012c}"
                color: Colors.primary
                font.family: Fonts.icons
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.iconScale * Settings.fontScale)
            }
        }
    }

    Text {
        width: parent.width
        visible: root.matches.length === 0
        text: "no application matches"
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
    }

    Text {
        width: parent.width
        visible: Mullvad.notice !== ""
        text: Mullvad.notice
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
    }
}
