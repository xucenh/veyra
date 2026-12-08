import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications
import qs.services
import qs.components.Networking

// One notification toast. Height is driven by its content (the host lays the
// column out from `entry.cardHeight`, reported by the Binding below, so card
// size and slot size can never disagree). The card uses the SAME border tuple
// as every panel (Settings.border / borderColor); Critical only swaps the
// colour to the error role and never counts down.
Item {
    id: root

    required property var entry

    // Flat: draw only the content, no card background/border/rounding. The
    // dynamic island uses this so the shell supplies the island's own surface
    // colour and notch curves instead of the toast's card styling.
    property bool flat: false

    // One source of truth for this card's height: content + padding, floored
    // so a notification with no body still looks like a card.
    readonly property real targetHeight: Math.max(content.implicitHeight + 22, 56)

    // Radius of the DRAWN card fill. The host's compositor blur region must use
    // this same value (grown by its 1px outset): Region rasterizes its rounded
    // rect inward, so a radius smaller than the fill's cuts the blur inside the
    // card's corner arcs and leaves a sharp crescent in each corner.
    readonly property real cardRadius: root.flat ? 0 : Radii.fixed(24)

    readonly property string urgencyColor: entry && entry.isCritical ? Colors.error : (entry && entry.urgency === NotificationUrgency.Low ? Colors.outline : Colors.primary)

    // Images embedded in the body are stripped (they are often tracking pixels
    // and render as blank boxes).
    readonly property string cleanBody: entry ? String(entry.body || "").replace(/<img\b[^>]*>/gi, "") : ""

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
        radius: root.cardRadius
        color: root.flat ? "transparent" : Settings.surface(Colors.surface_container_high)
        border.width: root.flat ? 0 : Settings.border
        border.color: root.entry && root.entry.isCritical ? Colors.error : Settings.borderColor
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

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: -1
                            radius: Radii.pill(width)
                            color: "transparent"
                            border.width: 1
                            border.color: root.urgencyColor
                            visible: root.entry && root.entry.isCritical
                        }
                    }

                    TintedIcon {
                        anchors.centerIn: parent
                        visible: !appIconImg.visible
                        width: Math.round(15 * Settings.iconScale)
                        height: width
                        path: Notifications.iconDir + "/notifications.svg"
                        tint: root.urgencyColor
                    }
                }

                Text {
                    width: parent.width - 18 - 8 - timeText.width - 8 - closeBtn.width - 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? (root.entry.app || "notification") : ""
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(12 * Settings.fontScale)
                    elide: Text.ElideRight
                }

                Text {
                    id: timeText
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? root.entry.timeText: ""
                    color: Colors.outline
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(11 * Settings.fontScale)
                }

                Rectangle {
                    id: closeBtn
                    width: 20
                    height: 20
                    radius: Radii.pill(width)
                    anchors.verticalCenter: parent.verticalCenter
                    color: closeArea.containsMouse ? Settings.innerSurface(Colors.surface_container_highest) : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "\u{f0156}"
                        color: closeArea.containsMouse ? Colors.error : Colors.on_surface_variant
                        font.family: Fonts.icons
                        font.pixelSize: Math.round(13 * Settings.fontScale)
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
                visible: text !== "" && root.entry && root.entry.summary !== ""
          text: root.entry ? root.entry.summary : ""
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(14 * Settings.fontScale)
                font.bold: true
                elide: Text.ElideRight
            }

            Row {
                width: parent.width
                spacing: 8
                visible: root.cleanBody !== "" || (root.entry && root.entry.image !== "")

                Text {
                    width: parent.width - (imageBox.visible ? imageBox.width + 8 : 0)
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.cleanBody
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(12 * Settings.fontScale)
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    textFormat: Text.StyledText
                    linkColor: Colors.primary
                    onLinkActivated: link => Qt.openUrlExternally(link)
                }

                Rectangle {
                    id: imageBox
                    width: 76
                    height: 43
                    radius: Radii.fixed(6)
                    anchors.verticalCenter: parent.verticalCenter
                    clip: true
                    color: Settings.innerSurface(Colors.surface_container)
                    visible: root.entry && root.entry.imageSource() !== ""

                    Image {
                        anchors.fill: parent
                        source: root.entry ? root.entry.imageSource() : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: false
                        sourceSize.width: 152
                        sourceSize.height: 86

                        Text {
                            anchors.centerIn: parent
                            visible: parent.status === Image.Error || parent.status === Image.Null
                            text: "\u{f02e9}"
                            color: Colors.outline
                            font.family: Fonts.icons
                            font.pixelSize: Math.round(16 * Settings.fontScale)
                        }
                    }
                }
            }

            // Action buttons. Icon shown when the client provides action icons;
            // the identifier is the icon name in that case.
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
                        width: actionLabel.implicitWidth + 18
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
                            id: actionLabel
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
                            onClicked: root.entry.invokeAction(actionBtn.modelData.identifier)
                        }
                    }
                }
            }

            // Inline reply (messaging apps that advertise it).
            Row {
                width: parent.width
                spacing: 6
                visible: root.entry && root.entry.hasInlineReply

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

                    Behavior on color {
                        enabled: Settings.animationsEnabled
                        ColorAnimation {
                            duration: 140
                        }
                    }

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

        // Countdown bar (Low/Normal only). Inset inside the card and anchored
        // at the horizontal center, so it shrinks symmetrically from both sides
        // towards the middle instead of draining to one edge. When the client
        // reports progress, it shows that instead.
        Rectangle {
            id: countdown
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            anchors.horizontalCenter: parent.horizontalCenter
            height: 3
            radius: Radii.pill(height)
            width: Math.max(0, (parent.width - 22) * (root.entry && root.entry.progress >= 0 ? root.entry.progress / 100 : (root.entry ? root.entry.progressFraction : 0)))
            color: root.entry && root.entry.progress >= 0 ? Colors.tertiary : root.urgencyColor
            visible: root.entry && root.entry.timeout > 0 && !root.entry.isCritical
                && !root.entry.resident && root.entry.toastState === "visible"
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
