import QtQuick
import Quickshell
import qs.services
import qs.components.Networking
import qs.components.Notifications

// The notification shade: every tracked notification (including restored ones
// from SQLite), with a clear-all button. Opening it drops all current toasts.
PopupBase {
    id: root

    readonly property int padding: 14
    readonly property int gap: 10
    readonly property int rowHeight: Math.round(barHeight * 1.6)
    readonly property int maxListHeight: Math.round(barHeight * 9)

    contentWidth: 380
    contentHeight: column.implicitHeight + padding * 2

    onIsOpenChanged: {
        if (isOpen) {
            Notifications.markSeen();
            Notifications.suppressToasts();
        }
    }

    Column {
        id: column
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap
        height: Math.max(implicitHeight, 0)

        Row {
            width: column.width
            spacing: 8

            Text {
                width: parent.width - clearBtn.width - 8
                anchors.verticalCenter: parent.verticalCenter
                text: Notifications.count > 0
                    ? "notifications (" + Notifications.count + ")" : "notifications"
                color: Colors.on_surface
                font.pixelSize: Math.round(root.barHeight * 0.46)
                font.bold: true
                elide: Text.ElideRight
            }

            ActionButton {
                id: clearBtn
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                label: "clear"
                visible: Notifications.count > 0
                onActivated: Notifications.clearAll()
            }
        }

        Text {
            width: column.width
            visible: Notifications.count === 0
            text: "no notifications"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.34)
        }

        ListView {
            id: list
            visible: Notifications.count > 0
            width: column.width
            height: Math.min(Notifications.count * (root.rowHeight + 8), root.maxListHeight)
            clip: true
            spacing: 8
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            model: Notifications.entries

            delegate: NotificationRow {
                required property var modelData

                width: list.width
                entry: modelData
            }
        }
    }
}
