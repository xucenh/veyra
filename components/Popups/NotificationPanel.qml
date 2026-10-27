import QtQuick
import Quickshell
import qs.services
import qs.components.Networking
import qs.components.Notifications

// The notification shade: every tracked notification (including restored ones
// from SQLite), with a do-not-disturb toggle and a clear-all (trash) button.
// Opening it drops all current toasts.
// Host content inside PopupHost (not a window): activation is driven by the
// host; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    readonly property int padding: 14
    readonly property int gap: 10
    readonly property int maxListHeight: Math.round(barHeight * 9)

    property real contentWidth: 380
    property real contentHeight: column.implicitHeight + padding * 2

    // Keyboard selection. The panel has no text field, so the arrows walk the
    // list, Enter opens the record, Delete removes it.
    property int selectedIndex: 0

    function clampedIndex() {
        return Math.max(0, Math.min(root.selectedIndex, Notifications.count - 1));
    }

    function select(i) {
        if (Notifications.count === 0) {
            root.selectedIndex = 0;
            return;
        }
        root.selectedIndex = ((i % Notifications.count) + Notifications.count) % Notifications.count;
        list.positionViewAtIndex(root.selectedIndex, ListView.Contain);
    }

    function openSelected() {
        const e = Notifications.entries[root.clampedIndex()];
        if (e)
            e.open();
    }

    function dismissSelected() {
        const e = Notifications.entries[root.clampedIndex()];
        if (e)
            Qt.callLater(() => Notifications.remove(e));
    }

    onActiveChanged: {
        if (active) {
            // History may still be waiting for Startup.warm; the panel must
            // never open empty just because it beat the background load.
            Notifications.ensureLoaded();
            Notifications.markSeen();
            Notifications.suppressToasts();
            root.selectedIndex = 0;
        }
    }

    function focusFirst() {
    }

    Column {
        id: column
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap
        height: Math.max(implicitHeight, 0)

        // Focus holder (no input field here): gives the window a focus target
        // so Esc reaches us and closes the host.
        Item {
            width: parent.width
            height: 0
            focus: root.active
            Keys.onEscapePressed: root.host.close()
            Keys.onDownPressed: root.select(root.selectedIndex + 1)
            Keys.onUpPressed: root.select(root.selectedIndex - 1)
            // Qt's Keys attached type has no onHomePressed/onEndPressed
            // signals (only onPressed); referencing them fails to compile.
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Home) {
                    root.select(0);
                    event.accepted = true;
                } else if (event.key === Qt.Key_End) {
                    root.select(Notifications.count - 1);
                    event.accepted = true;
                }
            }
            Keys.onReturnPressed: root.openSelected()
            Keys.onEnterPressed: root.openSelected()
            Keys.onDeletePressed: root.dismissSelected()
        }

        Row {
            width: column.width
            spacing: 8

            Text {
                width: parent.width - dndBtn.width - clearBtn.width - 16
                anchors.verticalCenter: parent.verticalCenter
                text: Notifications.count > 0
                    ? "notifications (" + Notifications.count + ")" : "notifications"
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.46 * Settings.fontScale)
                font.bold: true
                elide: Text.ElideRight
            }

            IconButton {
                id: dndBtn
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                iconSource: Notifications.stateIcon
                tint: Notifications.doNotDisturb ? Colors.primary : Colors.on_surface_variant
                onActivated: Notifications.doNotDisturb = !Notifications.doNotDisturb
            }

            IconButton {
                id: clearBtn
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                glyph: "\u{f01b4}"
                visible: Notifications.count > 0
                onActivated: Notifications.clearAll()
            }
        }

        Text {
            width: column.width
            visible: Notifications.count === 0
            text: Notifications.doNotDisturb
                ? "do not disturb \u2014 notifications will not pop up"
                : "no notifications"
          color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
            wrapMode: Text.WordWrap
        }

        ListView {
            id: list
            visible: Notifications.count > 0
            width: column.width
            // Always the true content height, capped: rows are content-sized,
            // so counting rows would be wrong.
            height: Math.min(list.contentHeight, root.maxListHeight)
            clip: true
            spacing: 8
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height

            // ScriptModel (not the raw array) so only added/removed delegates
            // are created/destroyed — that lets the add/remove/displaced
            // transitions run instead of the whole list snapping.
            // Gated on active: closing drops the model, which destroys the
            // row delegates (and their decoded images). Entries stay — the
            // capped (100) text records are the history feature.
            model: root.active ? notifModel : null

            ScriptModel {
                id: notifModel
                values: Notifications.entries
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

            delegate: NotificationRow {
                required property var modelData
                required property int index

                width: list.width
                entry: modelData
                selected: root.active && index === root.clampedIndex()
            }
        }
    }
}