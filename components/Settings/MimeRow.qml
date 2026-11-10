import QtQuick
import qs.services
import qs.components.Networking

// One MIME type row: friendly name + mime/exts on the left, a shared
// QsComboBox on the right (Qt Basic-style ComboBox underneath: outside-press
// + Esc close, slim 6px scrollbar, wheel trapped by the modal overlay).
//
// The combo lists "system default" first (picking it clears the user
// override) then every installed handler; picking a handler sets the user
// default. A stale user default (app uninstalled since) is appended so the
// current value stays visible. Single-open is enforced through
// MimeApps.openCombo: opening one row closes the others, and the settings
// list locks its own scrolling while a dropdown is out. Fully rounded card
// per the design rule; text truncates, never wraps.
Rectangle {
    id: root

    required property int barHeight
    property var entry: null

    readonly property string eff: entry ? (entry.userDefault !== "" ? entry.userDefault : (entry.sysDefault || "")) : ""
    readonly property string userDef: entry ? (entry.userDefault || "") : ""
    readonly property string sysDef: entry ? (entry.sysDefault || "") : ""
    readonly property bool comboEnabled: !!entry && (entry.handlers.length > 0 || root.eff !== "")

    // [{id, label, isSystem}]; the "" id is the system-default item.
    // Ids come from the daemon's page; names are resolved here, from the
    // daemon's application index (`Apps`), which unlike Quickshell's own also
    // knows the flatpak handlers.
    readonly property var comboItems: {
        if (!root.entry)
            return [];
        Apps.byId;
        const items = [];
        const sys = root.sysDef;
        items.push({
            id: "",
            label: sys !== "" ? "system default — " + MimeApps.appName(sys) : "system default (none)",
            isSystem: true
        });
        for (const h of (root.entry.handlers || [])) {
            items.push({
                id: h,
                label: MimeApps.appName(h),
                isSystem: false
            });
        }
        const u = root.userDef;
        if (u !== "" && u !== sys && (root.entry.handlers || []).indexOf(u) === -1) {
            items.push({
                id: u,
                label: MimeApps.appName(u),
                isSystem: false
            });
        }
        return items;
    }

    readonly property int currentIndex: {
        const items = root.comboItems;
        const u = root.userDef;
        if (u !== "") {
            for (let i = 0; i < items.length; i++) {
                if (!items[i].isSystem && items[i].id === u)
                    return i;
            }
        }
        return 0;
    }

    readonly property int comboWidth: 210

    function pick(index: int) {
        const item = root.comboItems[index];
        if (!item || !root.entry)
            return;
        if (item.isSystem)
            MimeApps.resetDefault(root.entry.mime);
        else
            MimeApps.setDefault(root.entry.mime, item.id);
    }

    width: parent ? parent.width : 0
    implicitHeight: mainRow.implicitHeight + 20
    color: Settings.innerSurface(Colors.surface_container_low)
    radius: Radii.fixed(16)

    Row {
        id: mainRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 10
        spacing: 8

        Column {
            id: infoCol
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - combo.width - parent.spacing

            Text {
                width: parent.width
                text: root.entry ? root.entry.desc : ""
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
                font.bold: true
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Text {
                width: parent.width
                text: root.entry ? (root.entry.mime + (root.entry.exts.length > 0 ? "  ·  " + root.entry.exts.map(e => "." + e).join(" ") : "")) : ""
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }

        QsComboBox {
            id: combo
            anchors.verticalCenter: parent.verticalCenter
            width: root.comboWidth
            barHeight: root.barHeight
            options: root.comboItems
            textRole: "label"
            targetIndex: root.currentIndex
            enabled: root.comboEnabled
            onActivated: (i) => root.pick(i)
            onOpened: {
                if (root.entry)
                    MimeApps.openCombo = root.entry.mime;
            }
            onClosed: {
                if (root.entry && MimeApps.openCombo === root.entry.mime)
                    MimeApps.openCombo = "";
            }
        }
    }

    // Single-open: another row's popup closes this one.
    Connections {
        target: MimeApps
        function onOpenComboChanged() {
            if (root.entry && MimeApps.openCombo !== root.entry.mime && combo.open)
                combo.close();
        }
    }
}
