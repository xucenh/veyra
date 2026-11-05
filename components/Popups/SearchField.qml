import QtQuick
import qs.services

// Shared pill search field (launcher / wallpaper / clipboard). `active` drives
// the primary border + which placeholder shows. All key handling stays with the
// parent via `keyPressed`: an event the parent leaves unaccepted keeps its
// default behavior (e.g. typing into the box).
Rectangle {
    id: root

    required property int barHeight

    property alias text: input.text
    property string idlePlaceholder: "press / to search"
    property string activePlaceholder: "type to search…"
    property bool active: true
    property string countText: ""
    // True once the compositor really granted the field the keyboard focus.
    // Panels retry focusInput() until then: the layer surface receives focus
    // a tick after opening, and an input without activeFocus shows no cursor.
    readonly property alias inputActive: input.activeFocus

    signal edited(string query)
    signal keyPressed(var event)
    // Emitted when the input gains focus, including a mouse click. Panels use
    // it to switch into "search" mode, otherwise a click would leave the panel
    // in vim/select mode and swallow j/k as motions instead of typing.
    signal focusGained

    function focusInput() {
        input.forceActiveFocus();
    }

    width: parent.width
    height: Math.round(barHeight * 1.05)
    radius: Radii.pill(height)
    color: Settings.innerSurface(Colors.surface_container_high)
    border.width: active ? 1 : 0
    border.color: Colors.primary

    Text {
        anchors.left: parent.left
        anchors.leftMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        visible: input.text.length === 0
        text: root.active ? root.activePlaceholder : root.idlePlaceholder
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
    }

    TextInput {
        id: input
        anchors.left: parent.left
        anchors.right: countLabel.left
        anchors.leftMargin: 16
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        focus: root.active
        color: Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.42 * Settings.fontScale)
        selectionColor: Colors.primary
        selectedTextColor: Colors.on_primary
        clip: true
        onTextChanged: root.edited(input.text)
        onActiveFocusChanged: {
            if (activeFocus)
                root.focusGained();
        }
        Keys.onPressed: event => root.keyPressed(event)
    }

    Text {
        id: countLabel
        anchors.right: parent.right
        anchors.rightMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        text: root.countText
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
    }
}
