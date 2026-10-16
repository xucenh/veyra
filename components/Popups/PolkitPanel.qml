import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.services
import qs.components.Networking

// PolicyKit authentication prompt. Same shape as the launcher: a PopupBase
// sliding down from the top-center of the bar (`anchorItem: null`).
//
// Driven by the daemon, not the user: `shell.qml` opens this on the focused
// bar whenever `Polkit.active` turns true. Requests queue FIFO inside
// Quickshell — one flow at a time until the queue drains.
PopupBase {
    id: root

    readonly property int padding: 16
    readonly property int gap: 10

    contentWidth: 400
    contentHeight: layout.implicitHeight + padding * 2
    contentColor: Colors.surface

    function submitCurrent() {
        if (!Polkit.interactionAvailable)
            return;
        Polkit.submit(secretField.text);
        secretField.clear();
    }

    onIsOpenChanged: {
        if (!isOpen)
            return;
        secretField.clear();
        Qt.callLater(() => secretField.focusInput());
    }

    // New request (or retry after a failed attempt): wipe the field, refocus.
    Connections {
        target: Polkit
        function onInteractionAvailableChanged() {
            if (Polkit.interactionAvailable && root.isOpen) {
                secretField.clear();
                Qt.callLater(() => secretField.focusInput());
            }
        }
        // Daemon cancelled or request finished: field must never retain text.
        function onActiveChanged() {
            if (!Polkit.active)
                secretField.clear();
        }
    }

    function handleKey(event) {
        if (event.key === Qt.Key_Escape) {
            Polkit.cancel();
            event.accepted = true;
        }
    }

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap

        Row {
            width: parent.width
            spacing: 12

            IconImage {
                anchors.verticalCenter: parent.verticalCenter
                width: 40
                height: 40
                source: Polkit.flow ? Quickshell.iconPath(Polkit.flow.iconName, true) : ""
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 52
                wrapMode: Text.Wrap
                text: Polkit.cleanMessage !== "" ? Polkit.cleanMessage : "Authentication required"
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
                font.bold: true
            }
        }

        Text {
            width: parent.width
            wrapMode: Text.Wrap
            visible: text !== ""
            text: (Polkit.flow && Polkit.flow.supplementaryMessage) || ""
            color: (Polkit.flow && Polkit.flow.supplementaryIsError)? Colors.error : Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
        }

        Text {
            width: parent.width
            wrapMode: Text.Wrap
            visible: Polkit.flow && Polkit.flow.failed
            text: "Sorry, that didn't work. Please try again."
            color: Colors.error
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
        }

        PasswordField {
            id: secretField
            barHeight: root.barHeight
            active: Polkit.interactionAvailable
            visible: Polkit.interactionAvailable
            placeholder: Polkit.cleanPrompt
            secret: Polkit.flow ? !Polkit.flow.responseVisible : true
            onAccepted: root.submitCurrent()
            onKeyPressed: event => root.handleKey(event)
        }

        Row {
            width: parent.width
            spacing: 8
            layoutDirection: Qt.RightToLeft

            ActionButton {
                barHeight: root.barHeight
                label: "Authenticate"
                accent: true
                onActivated: root.submitCurrent()
            }

            ActionButton {
                barHeight: root.barHeight
                label: "Cancel"
                onActivated: Polkit.cancel()
            }
        }

        Item {
            width: parent.width
            height: idRow.implicitHeight
            visible: Polkit.identities.length > 1

            Text {
                id: idRow
                anchors.centerIn: parent
                text: "authenticating as " + (Polkit.flow && Polkit.flow.selectedIdentity
                    ? Polkit.flow.selectedIdentity.displayName : "")
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            }
        }

        Text {
 width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "enter confirm · esc cancel"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
        }
    }

    Item {
        id: keys
        width: 0
        height: 0
        focus: root.isOpen
        Keys.onPressed: event => root.handleKey(event)
    }
}
