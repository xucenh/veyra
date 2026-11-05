import QtQuick
import QtQuick.Layouts
import qs.services

// On-screen display for volume / microphone / brightness changes. Slides down
// from the bar center (anchorItem null) like the launcher panel.
//
// Not interactive: no focus grab (it must never steal typing focus or be
// dismissed by a stray click) and the window mask is limited to the panel.
//
// Layout: a fixed-size Item holds the icon (centred both ways) so the icon's
// glyph width never nudges the slider; the slider then fills the rest of the
// row. Everything is vertically centred in the popup height.
PopupBase {
    id: root

    focusGrab: false

    readonly property int padding: 12
    readonly property int iconSlot: 24
    readonly property int trackHeight: 8

    contentWidth: 220
    contentHeight: 44
    // Complete pill: fully round on both ends.
    radius: Radii.pill(contentHeight)
    contentColor: Colors.surface_container

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: root.padding
        anchors.rightMargin: root.padding + 4
        spacing: 12

        // Fixed slot: the icon is centred inside it and cannot grow/shrink the
        // slider regardless of which glyph is shown.
        Item {
            Layout.preferredWidth: root.iconSlot
            Layout.preferredHeight: root.iconSlot
            Layout.alignment: Qt.AlignVCenter

            Text {
                anchors.centerIn: parent
                text: Osd.icon
                color: Colors.on_surface
                font.family: Fonts.icons
                font.pixelSize: Math.round(root.barHeight * 0.55 * Settings.fontScale)
            }
        }

        // Track, vertically centred; the fill grows from the left.
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: root.trackHeight
            Layout.alignment: Qt.AlignVCenter
            radius: Radii.pill(height)
            color: Settings.innerSurface(Colors.surface_container_highest)

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * Osd.value
                radius: parent.radius
                color: Osd.muted ? Colors.outline : Colors.primary

                Behavior on width {
                    enabled: Settings.animationsEnabled
                    NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                }
                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation { duration: 120 }
                }
            }
        }
    }
}
