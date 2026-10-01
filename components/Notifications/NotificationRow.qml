import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications
import qs.services

// One row in the notification panel. Same building blocks as the toast, plus a
// per-row remove button that also deletes the DB row.
Item {
    id: root

    required property var entry

    implicitHeight: row.height

    Rectangle {
        id: row
        width: parent.width
        height: layout.implicitHeight + 20
        radius: 12
        color: root.entry && root.entry.isCritical
            ? Qt.rgba(Colors.error.r, Colors.error.g, Colors.error.b, 0.12)
            : Colors.surface_container_high
        border.width: root.entry && root.entry.isCritical ? 1 : 0
        border.color: Colors.error

        Column {
            id: layout
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 10
            spacing: 6

            Row {
                width: parent.width
                spacing: 8

                IconImage {
                    id: rowIcon
                    anchors.verticalCenter: parent.verticalCenter
                    implicitSize: 16
                    source: root.entry ? root.entry.appIconSource() : ""
                    visible: source !== "" && status !== Image.Error
                }

                Text {
                    width: parent.width - 16 - 8 - timeLabel.width - 8 - removeBtn.width - 8
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !rowIcon.visible
                    text: root.entry ? (root.entry.app || "notification") : ""
                    color: Colors.on_surface_variant
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }

                Text {
                    id: timeLabel
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? root.entry.timeText : ""
                    color: Colors.outline
                    font.pixelSize: 11
                }

                Rectangle {
                    id: removeBtn
                    width: 22
                    height: 22
                    radius: 11
                    anchors.verticalCenter: parent.verticalCenter
                    color: removeArea.containsMouse ? Colors.surface_container_highest : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "\u{f01b4}"
                        color: removeArea.containsMouse ? Colors.error : Colors.on_surface_variant
                        font.family: "IosevkaTerm Nerd Font"
                        font.pixelSize: 13
                    }

                    MouseArea {
                        id: removeArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        // Deferred: destroying this row's entry synchronously
                        // would destroy the delegate while its own MouseArea
                        // handler is still on the stack.
                        onClicked: {
                            const e = root.entry;
                            Qt.callLater(() => Notifications.remove(e));
                        }
                    }
                }
            }

            Text {
                width: parent.width
                visible: text !== ""
                text: root.entry ? root.entry.summary : ""
                color: Colors.on_surface
                font.pixelSize: 14
                font.bold: true
                elide: Text.ElideRight
            }

            Text {
                width: parent.width
                visible: text !== ""
                text: root.entry ? root.entry.body : ""
                color: Colors.on_surface_variant
                font.pixelSize: 12
                wrapMode: Text.Wrap
                maximumLineCount: 4
                elide: Text.ElideRight
            }

            Rectangle {
                width: Math.min(parent.width, 160)
                height: Math.round(width * 9 / 16)
                radius: 8
                clip: true
                color: Colors.surface_container
                visible: root.entry && root.entry.image !== ""

                Image {
                    anchors.fill: parent
                    source: root.entry ? root.entry.imageSource() : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 320
                    sourceSize.height: 180
                }
            }

            Row {
                width: parent.width
                spacing: 6
                visible: root.entry && root.entry.actions.length > 0

                Repeater {
                    model: root.entry ? root.entry.actions : []

                    delegate: Rectangle {
                        id: actionBtn
                        required property var modelData
                        height: 26
                        width: actionText.width + 18
                        radius: 7
                        color: actionArea.containsMouse ? Colors.primary_container : Colors.surface_container_highest

                        Text {
                            id: actionText
                            anchors.centerIn: parent
                            text: actionBtn.modelData.text || ""
                            color: Colors.on_surface
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: actionArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const e = root.entry;
                                const id = actionBtn.modelData.identifier;
                                Qt.callLater(() => e.invokeAction(id));
                            }
                        }
                    }
                }
            }
        }

        // Below `content` so the remove/action buttons keep their clicks.
        MouseArea {
            anchors.fill: parent
            anchors.topMargin: 30
            z: -1
            cursorShape: Qt.PointingHandCursor
            onClicked: root.entry.open()
        }
    }
}
