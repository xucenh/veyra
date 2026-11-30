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

    // Keyboard selection (Panel arrows/Enter/Delete). Material state layer:
    // primary tint + outline, text stays readable.
    property bool selected: false

    // Collapsed rows are text only (body capped at 3 lines). Anything beyond
    // that — a full body, the notification image, the inline reply — is behind
    // the expand button, so a card is never taller than a regular one.
    property bool expanded: false

    readonly property bool hasImage: entry ? entry.imageSource() !== "" : false
    readonly property bool hasReply: entry ? (entry.hasInlineReply && entry.live) : false
    readonly property bool canExpand: root.hasImage || root.hasReply || bodyText.truncated

    // Recycled delegates keep their state: a different record starts collapsed.
    onEntryChanged: root.expanded = false

    readonly property string urgencyColor: entry && entry.isCritical ? Colors.error : (entry && entry.urgency === NotificationUrgency.Low ? Colors.outline : Colors.primary)
    readonly property string cleanBody: entry ? String(entry.body || "").replace(/<img\b[^>]*>/gi, "") : ""

    implicitHeight: row.height

    Rectangle {
        id: row
        width: parent.width
        height: layout.implicitHeight + 20
        radius: Radii.fixed(24)
        color: entry && entry.isCritical ? Qt.rgba(Colors.error.r, Colors.error.g, Colors.error.b, 0.12) : Settings.innerSurface(Colors.surface_container_high)
        border.width: root.selected || (entry && entry.isCritical) ? 1 : 0
        border.color: root.selected ? Colors.tertiary : Colors.error

        Behavior on border.width {
            enabled: Settings.animationsEnabled
            NumberAnimation {
                duration: 120
            }
        }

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
                    // The expand button is conditional: reserving its width
                    // while hidden left a dead gap before the delete icon.
                    width: parent.width - 16 - 8 - relText.width - 8
                        - (expandBtn.visible ? expandBtn.width + 8 : 0)
                        - removeBtn.width - 8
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

                // Expand toggle: long body, an image, or an inline reply.
                Rectangle {
                    id: expandBtn
                    width: 22
                    height: 22
                    radius: Radii.pill(width)
                    anchors.verticalCenter: parent.verticalCenter
                    color: expandArea.containsMouse ? Settings.innerSurface(Colors.surface_container_highest) : "transparent"
                    visible: root.canExpand || root.expanded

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
                    radius: Radii.pill(width)
                    anchors.verticalCenter: parent.verticalCenter
                    color: removeArea.containsMouse ? Settings.innerSurface(Colors.surface_container_highest) : "transparent"

                    Text {
                        anchors.centerIn: parent
                        // Cross, not the trash glyph: f01b4 carries a wide left
                        // bearing in this font and sat off-center in the pill.
                        text: "\u{f0156}"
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
                // Compact thumbnail (120x68), only while expanded: the full-size
                // image was what made these rows tower over the rest.
                width: Math.min(parent.width, 120)
                height: Math.round(width * 9 / 16)
                radius: Radii.fixed(8)
                clip: true
                color: Settings.innerSurface(Colors.surface_container)
                visible: root.expanded && root.hasImage

                Image {
                    anchors.fill: parent
                    source: root.entry ? root.entry.imageSource() : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize.width: 240
                    sourceSize.height: 136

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
                radius: Radii.pill(height)
                color: Settings.innerSurface(Colors.surface_container_highest)
                visible: root.entry && !root.entry.isCritical && !root.entry.resident && root.entry.toastState === "visible" && root.entry.progress >= 0

                Rectangle {
                    height: parent.height
                    radius: Radii.pill(height)
                    width: parent.width * (root.entry ? root.entry.progress / 100 : 0)
                    color: Colors.tertiary
                }
            }

            Row {
                width: parent.width
                spacing: 6
                visible: root.entry && root.entry.shownActions.length > 0

                Repeater {
                    model: root.entry ? root.entry.shownActions : []

                    delegate: Rectangle {
                        id: actionBtn
                        required property var modelData
                        height: 26
                        width: actionText.implicitWidth + 18
                        radius: Radii.pill(height)
                        color: actionArea.containsMouse ? Colors.primary : Settings.innerSurface(Colors.surface_container_highest)

                        Behavior on color {
                            enabled: Settings.animationsEnabled
                            ColorAnimation {
                                duration: 140
                            }
                        }

                        // No icon slot: an unresolvable identifier left a dead
                        // 12 px gap that read as an empty placeholder.
                        Text {
                            id: actionText
                            anchors.centerIn: parent
                            text: actionBtn.modelData.text || ""
                            color: actionArea.containsMouse ? Colors.on_primary : Colors.on_surface
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(11 * Settings.fontScale)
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
                visible: root.expanded && root.hasReply

                Rectangle {
                    width: parent.width - replySend.width - 6
                    height: 28
                    radius: Radii.pill(height)
                    color: Settings.innerSurface(Colors.surface_container)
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
                    radius: Radii.pill(width)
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
