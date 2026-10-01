import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.services

// One notification toast. Height is driven by its content (the host lays the
// column out from `entry.cardHeight`, reported by the Binding below, so card
// size and slot size can never disagree). Low and Normal look identical (no
// border, countdown bar); Critical gets an error-colored border and never
// counts down.
Item {
    id: root

    required property var entry

    // One source of truth for this card's height: content + padding, floored
    // so a notification with no body still looks like a card.
    readonly property real targetHeight: Math.max(content.implicitHeight + 22, 56)

    implicitHeight: targetHeight

    Binding {
        target: root.entry
        property: "cardHeight"
        value: root.targetHeight
        when: root.entry !== null
    }

    Rectangle {
        id: card
        width: parent.width
        // Host sizes this from `entry.cardHeight`; falls back to the measured
        // content height when the card is not yet in a layout.
        height: root.height > 0 ? root.height : root.targetHeight
        radius: 14
        color: Colors.surface_container_high
        border.width: root.entry && root.entry.isCritical ? 2 : 0
        border.color: Colors.error
        clip: true

        Column {
            id: content
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 11
            spacing: 6

            Row {
                width: parent.width
                height: 20
                spacing: 8

                Item {
                    width: 18
                    height: 18
                    anchors.verticalCenter: parent.verticalCenter

                    IconImage {
                        id: appIconImg
                        anchors.centerIn: parent
                        implicitSize: 18
                        source: root.entry ? root.entry.appIconSource() : ""
                        visible: source !== "" && status !== Image.Error
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !appIconImg.visible
                        text: "\u{f0f3}"
                        color: root.entry && root.entry.isCritical ? Colors.error : Colors.primary
                        font.family: "IosevkaTerm Nerd Font"
                        font.pixelSize: 15
                    }
                }

                Text {
                    width: parent.width - 18 - 8 - timeText.width - 8 - closeBtn.width - 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? (root.entry.app || "notification") : ""
                    color: Colors.on_surface_variant
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }

                Text {
                    id: timeText
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? root.entry.timeText : ""
                    color: Colors.outline
                    font.pixelSize: 11
                }

                Rectangle {
                    id: closeBtn
                    width: 20
                    height: 20
                    radius: 10
                    anchors.verticalCenter: parent.verticalCenter
                    color: closeArea.containsMouse ? Colors.surface_container_highest : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "\u{f0156}"
                        color: closeArea.containsMouse ? Colors.error : Colors.on_surface_variant
                        font.family: "IosevkaTerm Nerd Font"
                        font.pixelSize: 13
                    }

                    MouseArea {
                        id: closeArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Notifications.dismissToast(root.entry)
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

            Row {
                width: parent.width
                spacing: 8
                visible: (root.entry && root.entry.body !== "")
                    || (root.entry && root.entry.image !== "")

                Text {
                    width: parent.width - (imageBox.visible ? imageBox.width + 8 : 0)
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? root.entry.body : ""
                    color: Colors.on_surface_variant
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }

                Rectangle {
                    id: imageBox
                    width: 76
                    height: 43
                    radius: 6
                    anchors.verticalCenter: parent.verticalCenter
                    clip: true
                    color: Colors.surface_container
                    visible: root.entry && root.entry.image !== ""

                    Image {
                        anchors.fill: parent
                        source: root.entry ? root.entry.imageSource() : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: 152
                        sourceSize.height: 86
                    }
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
                        width: actionLabel.width + 18
                        radius: 7
                        color: actionArea.containsMouse ? Colors.primary_container : Colors.surface_container_highest

                        Text {
                            id: actionLabel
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
                            onClicked: root.entry.invokeAction(actionBtn.modelData.identifier)
                        }
                    }
                }
            }
        }

        // Countdown bar (Low/Normal only). Inset inside the card and anchored
        // at the horizontal center, so it shrinks symmetrically from both sides
        // towards the middle instead of draining to one edge.
        Rectangle {
            id: countdown
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            anchors.horizontalCenter: parent.horizontalCenter
            height: 3
            radius: height / 2
            width: Math.max(0, (parent.width - 22) * (root.entry ? root.entry.progress : 0))
            color: Colors.primary
            visible: root.entry && !root.entry.isCritical && !root.entry.resident
                     && root.entry.toastState === "visible"
        }

        HoverHandler {
            onHoveredChanged: {
                if (!root.entry)
                    return;
                root.entry.hovered = hovered;
                if (hovered)
                    root.entry.pauseCountdown();
                else
                    root.entry.resumeCountdown();
            }
        }

        // Below `content` so action buttons keep their clicks.
        MouseArea {
            anchors.fill: parent
            anchors.topMargin: 34
            z: -1
            cursorShape: Qt.PointingHandCursor
            onClicked: root.entry.open()
        }
    }
}
