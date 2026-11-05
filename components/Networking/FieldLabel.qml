import QtQuick
import qs.services

Column {
    id: root

    required property int barHeight
    property string label: ""
    property string placeholder: ""
    property string value: ""
    property bool masked: false
    property string trailingGlyph: ""

    signal edited(string value)
    signal trailingActivated

    spacing: 6

    Text {
        text: root.label
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
    }

    Rectangle {
        width: parent.width
        height: Math.round(root.barHeight * 0.86)
        radius: Radii.pill(height)
        color: Settings.innerSurface(Colors.surface_container_high)
        border.width: 1
        border.color: input.activeFocus ? Colors.primary : Colors.outline_variant

        Behavior on border.color {
            enabled: Settings.animationsEnabled
            ColorAnimation { duration: 150 }
        }

        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: root.trailingGlyph !== "" ? Math.round(root.barHeight * 0.8) : 12
            verticalAlignment: TextInput.AlignVCenter
            text: root.value
            color: Colors.on_surface
            echoMode: root.masked ? TextInput.Password : TextInput.Normal
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
            selectByMouse: true
            onTextEdited: root.edited(text)

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: input.text.length === 0 && !input.activeFocus
                text: root.placeholder
                color: Colors.on_surface_variant
                font: input.font
                opacity: 0.6
            }
        }

        Text {
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            visible: root.trailingGlyph !== ""
            text: root.trailingGlyph
            color: Colors.on_surface_variant
            font.family: Fonts.icons
            font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)

            MouseArea {
                anchors.fill: parent
                anchors.margins: -8
                cursorShape: Qt.PointingHandCursor
                onClicked: root.trailingActivated()
            }
        }
    }
}
