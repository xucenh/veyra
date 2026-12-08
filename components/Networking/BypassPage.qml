import QtQuick
import Quickshell
import Quickshell.Widgets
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

    // Desktop-entry index — the daemon's, which is the only one that includes
    // the flatpak export dirs (Quickshell's own index omits them unless the
    // session exported them before the shell started).
    readonly property var apps: Apps.all

    readonly property var matches: {
        const q = root.query.trim().toLowerCase();
        const out = [];
        for (const e of root.apps) {
            if (!e || !e.id)
                continue;
            // `Apps` carries NoDisplay entries for name lookups; a rule picker
            // must not offer `throne-url-handler.desktop` next to `Throne`.
            if (e.noDisplay)
                continue;
            const name = String(e.name || e.id);
            if (q !== "" && name.toLowerCase().indexOf(q) < 0
                    && String(e.id).toLowerCase().indexOf(q) < 0)
                continue;
            out.push({
                id: e.id,
                name: name,
                icon: e.icon || "",
                // Rules already set are listed FIRST (see the sort below).
                // `Launcher.isBypassed` normalizes the stored variants; a raw
                // indexOf on the id missed suffix-less rules.
                on: Launcher.isBypassed({ id: e.id, name: name, startupClass: e.startupClass || "" })
            });
        }
        out.sort((a, b) => (b.on ? 1 : 0) - (a.on ? 1 : 0)
            || a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
        return out.slice(0, 60);
    }

    // Live exclusions carry only the process name (`comm`), so the icon comes
    // from a heuristic lookup — missing is normal, not an error.
    function iconFor(name) {
        return Apps.iconFor(String(name || ""));
    }

    readonly property var excludedRowsModel: Mullvad.excluded

    spacing: root.gap

    signal pickRequested()

    Component.onCompleted: {
        Apps.load();
        Mullvad.refreshExcluded();
    }
    // Opening the tab refreshes the live list AND forces focus into the search
    // field: the field inherits `visible`, so its own onVisibleChanged never
    // fires and the cursor stayed hidden until the first keystroke. The layer
    // surface only receives the keyboard a tick after the panel opens, which is
    // what the retry Timer below is for.
    onVisibleChanged: {
        if (!root.visible)
            return;
        Mullvad.refreshExcluded();
        Qt.callLater(() => field.focusInput());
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

            IconImage {
                id: exIcon
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                implicitSize: Math.round(root.barHeight * 0.5)
                smooth: true
                source: {
                    const ic = root.iconFor(exRow.modelData.name);
                    return ic !== "" ? Quickshell.iconPath(ic, true) : "";
                }
                visible: source !== "" && status !== Image.Error
            }

            Text {
                anchors.left: exIcon.visible ? exIcon.right : parent.left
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

    // Master switch for the PERSISTENT app rules ONLY. The daemon's live
    // per-PID exclusions (taskbar toggle, niri window picker) and the launcher's
    // ctrl+enter one-shot are separate mechanisms and stay available: turning
    // this off just stops wrapping these apps in `mullvad-exclude` at launch.
    Row {
        width: parent.width
        height: implicitHeight
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - rulesSwitch.width - 8
            text: "bypass these apps at launch"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
            elide: Text.ElideRight
        }

        ToggleSwitch {
            id: rulesSwitch
            anchors.verticalCenter: parent.verticalCenter
            barHeight: root.barHeight
            checked: Settings.mullvadBypassEnabled
            onToggled: Settings.setMullvadBypassEnabled(!Settings.mullvadBypassEnabled)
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
        countText: Settings.mullvadBypass.length + " app rules"
        onEdited: q => root.query = q
    }

    Timer {
        interval: 40
        repeat: true
        running: root.visible && !field.inputActive
        onTriggered: field.focusInput()
    }

    ListView {
        width: parent.width
        height: Math.min(root.matches.length, root.maxRows) * root.rowH
        boundsBehavior: Flickable.StopAtBounds
        spacing: 1
        clip: true
        model: appModel
        interactive: contentHeight > height
        // Rules still editable while the master switch is off — dimmed so it is
        // obvious they are not being applied at launch.
        opacity: Settings.mullvadBypassEnabled ? 1 : 0.5

        ScriptModel {
            id: appModel
            values: root.matches
        }

        delegate: Rectangle {
            id: appRow
            required property var modelData

            readonly property bool on: Launcher.isBypassed(appRow.modelData)

            width: ListView.view ? ListView.view.width : 0
            height: root.rowH
            radius: Radii.pill(height)
            color: rowHover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent"

            MouseArea {
                id: rowHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Settings.mullvadBypassSet(appRow.modelData.id, !appRow.on)
            }

            IconImage {
                id: appIcon
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                implicitSize: Math.round(root.barHeight * 0.5)
                smooth: true
                source: appRow.modelData.icon !== ""
                    ? Quickshell.iconPath(appRow.modelData.icon, true) : ""
                visible: source !== "" && status !== Image.Error
            }

            Text {
                anchors.left: appIcon.visible ? appIcon.right : parent.left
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
