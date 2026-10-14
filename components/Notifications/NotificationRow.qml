import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications
import qs.services
import qs.components.Networking

// One row in the notification panel. Same building blocks as the toast, plus a
// per-row remove button that also deletes the DB row, and a click-to-expand
// body for long messages.
Item {
    id: root

    required property var entry

    property bool expanded: false

    readonly property string urgencyColor: entry && entry.isCritical ? Colors.error : (entry && entry.urgency === NotificationUrgency.Low ? Colors.outline : Colors.primary)
    readonly property string cleanBody: entry ? String(entry.body || "").replace(/<img\b[^>]*>/gi, "") : ""

    implicitHeight: row.height

    Rectangle {
        id: row
        width: parent.width
        height: layout.implicitHeight + 20
        radius: 24
        color: entry && entry.isCritical ? Qt.rgba(Colors.error.r, Colors.error.g, Colors.error.b, 0.12) : Colors.surface_container_high
        border.width: entry && entry.isCritical ? 1 : 0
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

                Item {
                    width: 16
                    height: 16
                    anchors.verticalCenter: parent.verticalCenter

                    IconImage {
                        id: rowIcon
                        anchors.centerIn: parent
                        implicitSize: 16
                        source: root.entry ? root.entry.appIconSource() : ""
                        visible: source !== "" && status !== Image.Error
                    }

                    TintedIcon {
                        anchors.centerIn: parent
                        visible: !rowIcon.visible
                        width: Math.round(13 * Settings.iconScale)
                        height: width
                        path: Notifications.iconDir + "/notifications.svg"
                        tint: root.urgencyColor
                    }
                }

                Text {
                    width: parent.width - 16 - 8 - relText.width - 8 - expandBtn.width - 8 - removeBtn.width - 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? (root.entry.app || "notification") : ""
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(12 * Settings.fontScale)
                    elide: Text.ElideRight
                }

                Text {
                    id: relText
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? root.entry.relTime: ""
                    color: Colors.outline
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(11 * Settings.fontScale)
                }

                // Expand toggle, only when the body actually overflows.
                Rectangle {
                    id: expandBtn
                    width: 22
                    height: 22
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: expandArea.containsMouse ? Colors.surface_container_highest : "transparent"
                    visible: bodyText.truncated || root.expanded

                    Text {
                        anchors.centerIn: parent
                        text: root.expanded ? "\u{f0140}" : "\u{f0142}"
                        rotation: root.expanded ? 180 : 0
                        color: expandArea.containsMouse ? Colors.primary : Colors.on_surface_variant
                        font.family: Fonts.icons
                        font.pixelSize: Math.round(13 * Settings.fontScale)
                    }

                    MouseArea {
                        id: expandArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.expanded = !root.expanded
                    }
                }

                Rectangle {
                    id: removeBtn
                    width: 22
                    height: 22
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: removeArea.containsMouse ? Colors.surface_container_highest : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "\u{f01b4}"
                        color: removeArea.containsMouse ? Colors.error : Colors.on_surface_variant
                        font.family: Fonts.icons
                        font.pixelSize: Math.round(13 * Settings.fontScale)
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
                font.family: Fonts.regular
                font.pixelSize: Math.round(14 * Settings.fontScale)
                font.bold: true
                elide: Text.ElideRight
            }

            Text {
                id: bodyText
                width: parent.width
                visible: text !== ""
                text: root.cleanBody
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(12 * Settings.fontScale)
                wrapMode: Text.Wrap
                maximumLineCount: root.expanded ? -1 : 3
                elide: root.expanded ? Text.ElideNone : Text.ElideRight
                textFormat: Text.StyledText
                linkColor: Colors.primary
                onLinkActivated: link => Qt.openUrlExternally(link)
            }

            Rectangle {
                width: Math.min(parent.width, 200)
                height: Math.round(width * 9 / 16)
                radius: 8
                clip: true
                color: Colors.surface_container
                visible: root.entry && root.entry.imageSource() !== ""

                Image {
                    anchors.fill: parent
                    source: root.entry ? root.entry.imageSource() : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize.width: 400
                    sourceSize.height: 225

                    Text {
                        anchors.centerIn: parent
                        visible: parent.status === Image.Error || parent.status === Image.Null
                        text: "\u{f02e9}"
                        color: Colors.outline
                        font.family: Fonts.icons
                        font.pixelSize: Math.round(18 * Settings.fontScale)
                    }
                }
            }

            // Progress or countdown.
            Rectangle {
                width: parent.width
                height: 3
                radius: height / 2
                color: Colors.surface_container_highest
                visible: root.entry && !root.entry.isCritical && !root.entry.resident && root.entry.toastState === "visible" && root.entry.progress >= 0

                Rectangle {
                    height: parent.height
                    radius: height / 2
                    width: parent.width * (root.entry ? root.entry.progress / 100 : 0)
                    color: Colors.tertiary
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
                        width: actionRow.width + 18
                        radius: height / 2
                        color: actionArea.containsMouse ? Colors.primary : Colors.surface_container_highest

                        Behavior on color {
                            enabled: Settings.animationsEnabled
                            ColorAnimation {
                                duration: 140
                            }
                        }

                        Row {
                            id: actionRow
                            anchors.centerIn: parent
                            spacing: 5

                            IconImage {
                                anchors.verticalCenter: parent.verticalCenter
                                implicitSize: 12
                                source: root.entry ? root.entry.actionIconSource(actionBtn.modelData.identifier) : ""
                                visible: source !== "" && status !== Image.Error
                            }

                            Text {
                                id: actionText
                                anchors.verticalCenter: parent.verticalCenter
                                text: actionBtn.modelData.text || ""
                                color: actionArea.containsMouse ? Colors.on_primary : Colors.on_surface
                                font.family: Fonts.regular
                                font.pixelSize: Math.round(11 * Settings.fontScale)
                            }
                        }

                        MouseArea {
                            id: actionArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const e = root.entry;
                                const id = actionBtn.modelData.identifier;
                                e.invokeAction(id);
                            }
                        }
                    }
                }
            }

            Row {
                width: parent.width
                spacing: 6
                visible: root.entry && root.entry.hasInlineReply && root.entry.live

                Rectangle {
                    width: parent.width - replySend.width - 6
                    height: 28
                    radius: height / 2
                    color: Colors.surface_container
                    border.width: 1
                    border.color: replyInput.activeFocus ? Colors.primary : Colors.outline_variant

                    TextInput {
                        id: replyInput
          anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 9
                        verticalAlignment: TextInput.AlignVCenter
                        color: Colors.on_surface
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(12 * Settings.fontScale)
                        selectByMouse: true
                        clip: true
            Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: parent.text === ""
                            text: root.entry ? root.entry.inlineReplyPlaceholder : "Reply"
                            color: Colors.outline
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(12 * Settings.fontScale)
                        }
                        Keys.onReturnPressed: {
                            root.entry.sendReply(text);
                            text = "";
                        }
                    }
                }

                Rectangle {
                    id: replySend
                    width: 28
                    height: 28
                    radius: width / 2
                    color: sendArea.containsMouse ? Qt.lighter(Colors.primary, 1.18) : Colors.primary

                    Text {
                        anchors.centerIn: parent
                        text: "\u{f048a}"
                        color: Colors.on_primary
                        font.family: Fonts.icons
                        font.pixelSize: Math.round(13 * Settings.fontScale)
                    }

                    MouseArea {
                        id: sendArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.entry.sendReply(replyInput.text);
                            replyInput.text = "";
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
