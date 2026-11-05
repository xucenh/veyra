import QtQuick
import qs.services

// Shared pill password/secret field (polkit, wifi PSK, anywhere a secret is
// typed). Single source of truth so echo behavior + styling stay consistent.
//
// `secret: true`  -> dots (TextInput.Password)
// `secret: false` -> plain text (TextInput.Normal)
Rectangle {
    id: root

    required property int barHeight

    property alias text: input.text
    property string placeholder: "Password"
    property bool secret: true
    property bool active: true

    signal edited(string value)
    signal accepted
    signal keyPressed(var event)
    signal focusGained

    function focusInput() {
        input.forceActiveFocus();
    }

    function clear() {
        input.text = "";
    }

    width: parent.width
    height: Math.round(barHeight * 1.05)
    radius: Radii.pill(height)
    color: Settings.innerSurface(Colors.surface_container_high)
    border.width: active ? 1 : 0
    border.color: Colors.primary

    Text {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        visible: input.text.length === 0
        elide: Text.ElideRight
        text: root.placeholder
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
    }

    TextInput {
        id: input
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        focus: root.active
        echoMode: root.secret ? TextInput.Password : TextInput.Normal
        color: Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.42 * Settings.fontScale)
        selectionColor: Colors.primary
        selectedTextColor: Colors.on_primary
        clip: true
        onTextChanged: root.edited(input.text)
        onAccepted: root.accepted()
        Keys.onPressed: event => root.keyPressed(event)
        onActiveFocusChanged: {
            if (activeFocus)
                root.focusGained();
        }
    }
}
