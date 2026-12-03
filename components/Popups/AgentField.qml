import QtQuick
import qs.services

// Compact single-line field for the Agents panel's inline "new session" form.
// SearchField is the shell's search pill and hardcodes `width: parent.width`,
// which makes it unusable inside a Row of two fields; this is the same visual
// language with an implicit width the form can size.
Rectangle {
    id: root

    required property int barHeight
    property alias text: input.text
    property string placeholder: ""
    property bool active: true

    readonly property alias inputActive: input.activeFocus

    signal edited(string value)
    signal keyPressed(var event)

    implicitWidth: Math.round(barHeight * 7)
    implicitHeight: Math.round(barHeight * 0.95)
    radius: Radii.pill(height)
    color: Settings.innerSurface(Colors.surface_container_high)
    border.width: input.activeFocus ? 1 : 0
    border.color: Colors.primary

    function focusInput() {
        input.forceActiveFocus();
    }

    Text {
        anchors.left: parent.left
        anchors.leftMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        visible: input.text.length === 0
        text: root.placeholder
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
    }

    TextInput {
        id: input
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        verticalAlignment: TextInput.AlignVCenter
        color: Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
        selectionColor: Colors.primary
        selectedTextColor: Colors.on_primary
        clip: true
        onTextChanged: root.edited(input.text)
        Keys.onPressed: event => root.keyPressed(event)
    }
}
