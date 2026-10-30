import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.services

// One launcher row: application icon + name. Selection pill is the ListView's
// shared highlight; rows only switch text colour when selected.
Item {
    id: root

    required property var entry
    property bool selected: false

    readonly property int rowHeight: Math.round(36 * 1.1)

    implicitHeight: rowHeight

    IconImage {
        id: icon
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        implicitSize: 22
        source: root.entry && root.entry.icon
            ? Quickshell.iconPath(root.entry.icon, true) : ""
        smooth: true
        visible: source !== "" && status !== Image.Error
    }

    Text {
        anchors.left: icon.visible ? icon.right : parent.left
        anchors.leftMargin: icon.visible ? 10 : 8
        anchors.right: mark.visible ? mark.left : parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        text: root.entry ? (root.entry.name || root.entry.id) : ""
        color: root.selected ? Colors.on_primary : Colors.on_surface
        font.family: Fonts.regular
        font.pixelSize: Math.round(14 * Settings.fontScale)
        elide: Text.ElideRight
    }

    // Split-tunneling marker: this launch goes outside the tunnel — the app has
    // a permanent rule, or ctrl is held (ctrl+enter bypasses for one launch).
    // Hidden unless the tunnel is up; a bypass icon with no VPN is noise.
    Text {
        id: mark
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        visible: Mullvad.connected
            && (Launcher.ctrlHeld
                || (Settings.mullvadBypassEnabled && Launcher.isBypassed(root.entry)))
        text: "\udb80\udcfb"
        color: root.selected ? Colors.on_primary
            : Launcher.ctrlHeld ? Colors.primary : Colors.tertiary
        font.family: Fonts.icons
        font.pixelSize: Math.round(14 * Settings.iconScale * Settings.fontScale)
    }
}
