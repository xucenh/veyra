import QtQuick
import QtQuick.Layouts
import qs.services

// OSD visuals: the icon slot + level track. Shared by the standalone OsdPopup
// and the dynamic island pill, which draws this same content directly inside
// the resting island (no separate surface, no resize).
//
// The metrics are derived from barHeight so the row fits the pill's height as
// well as the taller standalone popup; at the default 36 px they reproduce the
// original fixed values (padding 12, icon 24, track 8).
Item {
    id: root

    property int barHeight: 36

    readonly property int padding: Math.round(root.barHeight * 0.33)
    readonly property int iconSlot: Math.round(root.barHeight * 0.66)
    readonly property int trackHeight: Math.max(4, Math.round(root.barHeight * 0.22))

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
