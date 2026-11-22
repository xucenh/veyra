import QtQuick
import qs.services
import qs.components.Networking

// Profile editor for one power mode: pick the mode, pick a profile to edit,
// then change its sparse overrides. Editing a profile that is NOT the active
// one only writes the DB; the ACTIVE profile applies live per change (see
// services/Profiles.qml). Clicking a row edits it, the play button applies it.
Column {
    id: root

    required property int barHeight

    property string editorMode: PowerMode.mode
    property string editingId: ""

    readonly property var editing: Profiles.byId(root.editingId)
    readonly property var modeRows: Profiles.rowsFor(root.editorMode)
    readonly property real smallSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)

    spacing: 14

    Component.onCompleted: {
        Profiles.ensureLoaded();
        root.syncEditing();
    }
    onEditorModeChanged: root.syncEditing()
    onEditingIdChanged: {
        if (root.editingId !== "")
            Profiles.ensureValues(root.editingId, false);
    }
    // The rows arrive asynchronously (Startup.warm / first panel open); adopt
    // the mode's selection once they exist.
    onModeRowsChanged: {
        if (root.editingId === "" || !Profiles.byId(root.editingId)) {
            if (root.modeRows.length > 0)
                root.syncEditing();
            else
                root.editingId = "";
        }
    }

    function syncEditing() {
        const list = Profiles.rowsFor(root.editorMode);
        if (list.length === 0) {
            root.editingId = "";
            return;
        }
        const sel = Profiles.selection[root.editorMode] || "";
        let pick = list[0];
        for (const r of list)
            if (r.id === sel)
                pick = r;
        root.editingId = pick.id;
    }

    function overridden(key) {
        // A payload that has not arrived yet is NOT "all inherited": keep the
        // chips neutral until the fetch lands (names-only list, see
        // services/Profiles.qml).
        return !!root.editing && Profiles.hasValues(root.editingId)
            && Profiles.valuesOf(root.editingId)[key] !== undefined;
    }

    function effective(key) {
        return root.overridden(key) ? Profiles.valuesOf(root.editingId)[key]
            : Profiles.currentValue(key);
    }

    function setKey(key, v) {
        if (root.editing)
            Profiles.setValue(root.editing.id, key, v);
    }

    function toggleKey(key) {
        if (!root.editing)
            return;
        if (root.overridden(key))
            Profiles.clearValue(root.editing.id, key);
        else
            Profiles.setValue(root.editing.id, key, Profiles.currentValue(key));
    }

    // ── mode ─────────────────────────────────────────────────────────────
    Row {
        width: parent.width
        spacing: 8

        Repeater {
            model: PowerMode.modes

            delegate: Rectangle {
                required property var modelData

                readonly property bool selected: root.editorMode === modelData

                width: (root.width - 16) / 3
                height: Math.round(root.barHeight * 0.86)
                radius: Radii.pill(height)
                color: selected ? Colors.primary
                    : (modeHover.containsMouse ? Settings.innerSurface(Colors.surface_container_high)
                        : "transparent")
                border.width: selected ? 0 : Settings.border
                border.color: Colors.outline_variant

                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation { duration: 140 }
                }

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 16
                    horizontalAlignment: Text.AlignHCenter
                    text: parent.modelData
                    color: parent.selected ? Colors.on_primary : Colors.on_surface
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                    font.bold: parent.selected
                    elide: Text.ElideRight
                }

                MouseArea {
                    id: modeHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.editorMode = parent.modelData
                }
            }
        }
    }

    // ── the mode's profiles ──────────────────────────────────────────────
    SettingsSection {
        width: parent.width
        title: "profiles · " + root.editorMode

        Repeater {
            model: root.modeRows

            delegate: Rectangle {
                required property var modelData

                readonly property bool active: Profiles.isActive(modelData.id)
                readonly property bool selected: root.editingId === modelData.id

                width: parent.width
                height: Math.round(root.barHeight * 0.96)
                radius: Radii.pill(height)
                color: active ? Colors.primary
                    : (selected ? Settings.innerSurface(Colors.surface_container_high)
                        : (rowHover.containsMouse ? Settings.innerSurface(Colors.surface_container_high)
                            : "transparent"))
                border.width: selected && !active ? Settings.border : 0
                border.color: Colors.primary

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    width: parent.width - (active ? 150 : 46)
                    text: modelData.name !== "" ? modelData.name : "(unnamed)"
                    color: parent.active ? Colors.on_primary : Colors.on_surface
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
                    font.bold: parent.active
                    elide: Text.ElideRight
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: applyBtn.left
                    anchors.rightMargin: 8
                    visible: parent.active
                    text: "active"
                    color: Colors.on_primary
                    font.family: Fonts.regular
                    font.pixelSize: root.smallSize
                }

                IconButton {
                    id: applyBtn

                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: deleteBtn.left
                    anchors.rightMargin: 2
                    barHeight: root.barHeight
                    glyph: "\u{f04b}"
                    tint: parent.active ? Colors.on_primary : Colors.on_surface_variant
                    visible: !parent.active
                    onActivated: Profiles.select(modelData.id)
                }

                IconButton {
                    id: deleteBtn

                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: 6
                    barHeight: root.barHeight
                    glyph: "\u{f01b4}"
                    tint: parent.active ? Colors.on_primary : Colors.on_surface_variant
                    // The selected/active profile is never deletable.
                    enabled: !parent.active
                    onActivated: {
                        Profiles.remove(modelData.id);
                        root.syncEditing();
                    }
                }

                MouseArea {
                    id: rowHover
                    anchors.fill: parent
                    anchors.rightMargin: 82
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.editingId = modelData.id
                }
            }
        }

        Row {
            width: parent.width
            spacing: 8

            ActionButton {
                width: (parent.width - 8) / 2
                barHeight: root.barHeight
                label: "new profile"
                onActivated: root.editingId = Profiles.add(root.editorMode)
            }

            ActionButton {
                width: (parent.width - 8) / 2
                barHeight: root.barHeight
                label: "capture desktop"
                enabled: !!root.editing
                onActivated: {
                    if (root.editing)
                        Profiles.captureInto(root.editing.id);
                }
            }
        }

        Text {
            width: parent.width
            visible: root.modeRows.length === 0
            text: "this mode has no profiles; switching to it applies the mode defaults. new profile = a capture of the current desktop"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: root.smallSize
            wrapMode: Text.WordWrap
        }
    }

    // ── sparse overrides ─────────────────────────────────────────────────
    SettingsSection {
        width: parent.width
        title: "editing"
        visible: !!root.editing
        height: visible ? implicitHeight : 0

        Text {
            width: parent.width
            text: (root.editing ? (root.editing.name !== "" ? root.editing.name
                : "(unnamed)") : "") + " · "
                + (Profiles.isLive(root.editingId)
                    ? "active: changes apply live"
                    : "not active: changes are saved, apply with the play button")
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: root.smallSize
            wrapMode: Text.WordWrap
        }

        FieldLabel {
            width: parent.width
            barHeight: root.barHeight
            label: "name"
            placeholder: "profile name"
            value: root.editing ? root.editing.name : ""
            onEdited: (v) => {
                if (root.editing)
                    Profiles.rename(root.editing.id, v);
            }
        }

        Row {
            width: parent.width
            spacing: 8

            ActionButton {
                width: (parent.width - 8) / 2
                barHeight: root.barHeight
                label: "clear overrides"
                onActivated: {
                    if (root.editing)
                        Profiles.clearAll(root.editing.id);
                }
            }

            Text {
                width: (parent.width - 8) / 2
                anchors.verticalCenter: parent.verticalCenter
                text: "inherit = leave the live value alone"
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: root.smallSize
                wrapMode: Text.WordWrap
            }
        }

        Text {
            width: parent.width
            visible: root.editorMode === "power-saver"
            text: "power-saver always forces shadows, transparency and blur off; animations stay under the profile's control"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: root.smallSize
            wrapMode: Text.WordWrap
        }
    }

    SettingsSection {
        width: parent.width
        title: "effects"
        visible: !!root.editing
        height: visible ? implicitHeight : 0

        Repeater {
            model: Profiles.keys.filter(k => k.group === "effects"
                && Profiles.keyVisible(k))

            delegate: ProfileField {
                required property var modelData

                width: parent.width
                barHeight: root.barHeight
                entry: modelData
                overridden: root.overridden(modelData.key)
                locked: root.editing
                    ? Profiles.isLocked(modelData.key, root.editing.mode) : false
                value: root.effective(modelData.key)
                onOverrideToggled: root.toggleKey(modelData.key)
                onValueEdited: (v) => root.setKey(modelData.key, v)
            }
        }
    }

    SettingsSection {
        width: parent.width
        title: "text"
        visible: !!root.editing
        height: visible ? implicitHeight : 0

        Repeater {
            model: Profiles.keys.filter(k => k.group === "text"
                && Profiles.keyVisible(k))

            delegate: ProfileField {
                required property var modelData

                width: parent.width
                barHeight: root.barHeight
                entry: modelData
                overridden: root.overridden(modelData.key)
                locked: root.editing
                    ? Profiles.isLocked(modelData.key, root.editing.mode) : false
                value: root.effective(modelData.key)
                onOverrideToggled: root.toggleKey(modelData.key)
                onValueEdited: (v) => root.setKey(modelData.key, v)
            }
        }
    }

    SettingsSection {
        width: parent.width
        title: "icons"
        visible: !!root.editing
        height: visible ? implicitHeight : 0

        Repeater {
            model: Profiles.keys.filter(k => k.group === "icons"
                && Profiles.keyVisible(k))

            delegate: ProfileField {
                required property var modelData

                width: parent.width
                barHeight: root.barHeight
                entry: modelData
                overridden: root.overridden(modelData.key)
                locked: root.editing
                    ? Profiles.isLocked(modelData.key, root.editing.mode) : false
                value: root.effective(modelData.key)
                onOverrideToggled: root.toggleKey(modelData.key)
                onValueEdited: (v) => root.setKey(modelData.key, v)
            }
        }
    }

    SettingsSection {
        width: parent.width
        title: "shape"
        visible: !!root.editing
        height: visible ? implicitHeight : 0

        Repeater {
            model: Profiles.keys.filter(k => k.group === "shape"
                && Profiles.keyVisible(k))

            delegate: ProfileField {
                required property var modelData

                width: parent.width
                barHeight: root.barHeight
                entry: modelData
                overridden: root.overridden(modelData.key)
                locked: root.editing
                    ? Profiles.isLocked(modelData.key, root.editing.mode) : false
                value: root.effective(modelData.key)
                onOverrideToggled: root.toggleKey(modelData.key)
                onValueEdited: (v) => root.setKey(modelData.key, v)
            }
        }
    }

    SettingsSection {
        width: parent.width
        title: "bar"
        visible: !!root.editing
        height: visible ? implicitHeight : 0

        Repeater {
            model: Profiles.keys.filter(k => k.group === "bar"
                && Profiles.keyVisible(k))

            delegate: ProfileField {
                required property var modelData

                width: parent.width
                barHeight: root.barHeight
                entry: modelData
                overridden: root.overridden(modelData.key)
                locked: root.editing
                    ? Profiles.isLocked(modelData.key, root.editing.mode) : false
                value: root.effective(modelData.key)
                onOverrideToggled: root.toggleKey(modelData.key)
                onValueEdited: (v) => root.setKey(modelData.key, v)
            }
        }
    }

    SettingsSection {
        width: parent.width
        title: "bar layout"
        visible: !!root.editing
        height: visible ? implicitHeight : 0

        ProfileField {
            width: parent.width
            barHeight: root.barHeight
            entry: ({ key: "barLayout", label: "widgets and zones", kind: "none" })
            overridden: root.overridden("barLayout")
            locked: false
            onOverrideToggled: root.toggleKey("barLayout")
        }

        BarEditor {
            id: barEditor

            width: parent.width
            layout: root.editing ? Profiles.layoutOf(root.editing.id) : null
            onMoveRequested: (kind, zone, index) => {
                if (root.editing)
                    Profiles.moveWidget(root.editing.id, kind, zone, index);
            }
        }
    }
}
