import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Widgets
import qs.services

// One MIME type row: friendly name + mime/exts on the left, a combo box on
// the right built on QtQuick.Controls ComboBox (native popup: outside-press
// and Esc close it, delegates die with the popup via delegateModel, native
// ScrollBar when the list overflows).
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
    // Guards syncIndex against the combo's own currentIndexChanged.
    property bool syncing: false

    readonly property string eff: entry ? MimeApps.effectiveOf(entry) : ""
    readonly property string userDef: entry ? (MimeApps.userDefaults[entry.mime] || "") : ""
    readonly property string sysDef: entry ? (entry.sysDefault || "") : ""
    readonly property bool comboEnabled: !!entry && (entry.handlers.length > 0 || root.eff !== "")

    // [{id, label, icon, isSystem}]; the "" id is the system-default item.
    readonly property var comboItems: {
        if (!root.entry)
            return [];
        MimeApps.userDefaults;
        root.entryById;
        const items = [];
        const sys = root.sysDef;
        items.push({
            id: "",
            label: sys !== "" ? "system default — " + MimeApps.appName(sys) : "system default (none)",
            icon: MimeApps.appIcon(sys),
            isSystem: true
        });
        for (const h of (root.entry.handlers || [])) {
            items.push({
                id: h,
                label: MimeApps.appName(h),
                icon: MimeApps.appIcon(h),
                isSystem: false
            });
        }
        const u = root.userDef;
        if (u !== "" && u !== sys && (root.entry.handlers || []).indexOf(u) === -1) {
            items.push({
                id: u,
                label: MimeApps.appName(u),
                icon: MimeApps.appIcon(u),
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

    readonly property var currentItem: root.comboItems.length > 0
        ? root.comboItems[Math.max(0, Math.min(root.currentIndex, root.comboItems.length - 1))] : null

    readonly property int comboWidth: 210
    readonly property int boxHeight: Math.round(root.barHeight * 0.86)
    readonly property int rowH: Math.round(root.barHeight * 0.78)

    function pick(item) {
        if (!item || !root.entry)
            return;
        if (item.isSystem)
            MimeApps.resetDefault(root.entry.mime);
        else
            MimeApps.setDefault(root.entry.mime, item.id);
    }

    // The box always shows the true default: push our index into the combo.
    // User-driven index changes that bypass activation (arrow cycling while
    // closed) are reverted the same way.
    function syncIndex() {
        const i = root.currentIndex;
        if (combo.currentIndex !== i) {
            root.syncing = true;
            combo.currentIndex = i;
            root.syncing = false;
        }
    }

    onCurrentIndexChanged: root.syncIndex()
    onComboItemsChanged: root.syncIndex()

    width: parent ? parent.width : 0
    implicitHeight: mainRow.implicitHeight + 20
    color: Colors.surface_container_low
    radius: 16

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

        ComboBox {
            id: combo
            anchors.verticalCenter: parent.verticalCenter
            width: root.comboWidth
            height: root.boxHeight
            enabled: root.comboEnabled
            model: root.comboItems
            textRole: "label"
            // No Control insets: our content margins are the only spacing,
            // so box text and item text share one left edge.
            padding: 0
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)

            Component.onCompleted: root.syncIndex()
            onActivated: (index) => root.pick(root.comboItems[index])
            onCurrentIndexChanged: {
                if (!root.syncing)
                    root.syncIndex();
            }

            background: Rectangle {
                radius: combo.height / 2
                color: combo.enabled && combo.hovered ? Colors.surface_container_highest : Colors.surface_container_high
                border.width: 1
                border.color: combo.popup.visible ? Colors.primary : Colors.outline_variant
            }

            contentItem: Row {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 34
                spacing: 8

                IconImage {
                    anchors.verticalCenter: parent.verticalCenter
                    implicitSize: Math.round(root.barHeight * 0.44)
                    source: root.currentItem ? root.currentItem.icon : ""
                    visible: source !== ""
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - x
                    text: root.currentItem ? root.currentItem.label : ""
                    color: Colors.on_surface
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            indicator: Text {
                x: combo.width - width - 12
                y: (combo.height - height) / 2
                text: "\u{f0140}"
                rotation: combo.popup.visible ? 180 : 0
                color: Colors.on_surface_variant
                font.family: Fonts.icons
                font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)

                Behavior on rotation {
                    enabled: Settings.animationsEnabled
                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                }
            }

            delegate: ItemDelegate {
                required property var modelData
                required property int index
                width: combo.width - 8
                height: root.rowH
                hoverEnabled: true
                highlighted: combo.currentIndex === index
                // No delegate insets: same 12px left edge as the box text.
                padding: 0

                background: Rectangle {
                    radius: height / 2
                    color: (parent.hovered || parent.highlighted || parent.down)
                        ? Colors.surface_container_high : "transparent"
                }

                contentItem: Row {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 8

                    IconImage {
                        anchors.verticalCenter: parent.verticalCenter
                        implicitSize: Math.round(root.barHeight * 0.44)
                        source: modelData.icon || ""
                        visible: source !== ""
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x
                        text: modelData.label
                        color: combo.currentIndex === index ? Colors.primary : Colors.on_surface
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                        font.bold: combo.currentIndex === index
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                }
            }

            popup: Popup {
                y: combo.height + 4
                width: combo.width
                implicitHeight: Math.min(root.comboItems.length, 6) * root.rowH + 8
                padding: 4
                closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

                background: Rectangle {
                    radius: 10
                    color: Colors.surface_container_highest
                    border.width: 1
                    border.color: Colors.outline_variant
                }

                contentItem: ListView {
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: combo.popup.visible ? combo.delegateModel : null

                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                        // Pin the whole bar narrow: without an explicit
                        // width the style default groove stretches wide
                        // behind the thumb.
                        implicitWidth: 6
                        padding: 0

                        background: Item {
                            implicitWidth: 6
                        }
                        contentItem: Rectangle {
                            implicitWidth: 6
                            radius: 3
                            color: Colors.primary
                        }
                    }
                }

                onVisibleChanged: {
                    if (!root.entry)
                        return;
                    if (visible) {
                        if (MimeApps.openCombo !== root.entry.mime)
                            MimeApps.openCombo = root.entry.mime;
                    } else if (MimeApps.openCombo === root.entry.mime) {
                        MimeApps.openCombo = "";
                    }
                }
            }
        }
    }

    // Single-open: another row's popup closes this one.
    Connections {
        target: MimeApps
        function onOpenComboChanged() {
            if (root.entry && MimeApps.openCombo !== root.entry.mime && combo.popup.visible)
                combo.popup.close();
        }
    }
}
