import QtQuick
import Quickshell.Services.Mpris
import Quickshell.Widgets
import qs.services
import qs.components.Networking

Item {
    id: root

    required property int barHeight
    implicitHeight: art.height

    signal panelRequested

    readonly property var player: Media.active
    // Hold a position ref only while on screen (ticker runs only then).
    property bool _posHeld: false
    function _syncPosRef(wanted) {
        if (wanted === _posHeld) return;
        _posHeld = wanted;
        if (wanted) Media.addPositionRef();
        else Media.removePositionRef();
    }
    onVisibleChanged: _syncPosRef(visible)
    Component.onCompleted: _syncPosRef(visible)
    Component.onDestruction: _syncPosRef(false)
    readonly property real frac: {
        if (!player || !player.lengthSupported || player.length <= 0)
            return 0;
        return Math.max(0, Math.min(1, player.position / player.length));
    }

    ClippingRectangle {
        id: art
        width: Math.round(root.barHeight * 2.4)
        height: width
        radius: Radii.fixed(16)
        color: Settings.innerSurface(Colors.surface_container_highest)

        Text {
            anchors.centerIn: parent
            visible: Media.artUrl === ""
            text: Media.isPlaying ? "\u{f04b}" : "\u{f075a}"
            color: Media.isPlaying ? Colors.primary : Colors.on_surface_variant
            font.family: Fonts.icons
            font.pixelSize: Math.round(root.barHeight * 0.9 * Settings.fontScale)
        }

        Image {
            anchors.fill: parent
            visible: root.visible && Media.artUrl !== ""
            source: root.visible ? Media.artUrl : ""
            // no global pixmap cache: decoded art is freed with the image
            cache: false
            fillMode: Image.PreserveAspectCrop
            smooth: true
            // Never decode album art at its native size.
            sourceSize.width: Math.max(1, Math.round(width))
            sourceSize.height: Math.max(1, Math.round(height))
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.panelRequested()
        }
    }

    Column {
        anchors.left: art.right
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 7

        Text {
            width: parent.width
            text: Media.hasTrack ? Media.title : "nothing playing"
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.42 * Settings.fontScale)
            font.bold: true
            elide: Text.ElideRight
        }

        Text {
            width: parent.width
            text: Media.hasTrack ? Media.artist : "\u2014"
      color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
            elide: Text.ElideRight
        }

        Rectangle {
            width: parent.width
            height: 5
            radius: Radii.pill(height)
            color: Settings.innerSurface(Colors.surface_container_highest)

            Rectangle {
                width: parent.width * root.frac
                height: parent.height
                radius: parent.radius
                color: Colors.primary
            }
        }

        Row {
            spacing: 8

            IconButton {
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\udb81\udcae"
                tint: (root.player && root.player.canGoPrevious)
                    ? Colors.on_surface_variant : Colors.outline
                onActivated: {
                    if (root.player) Media.previous();
                }
            }

            IconButton {
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: Media.isPlaying ? "\u{f04c}" : "\u{f04b}"
                tint: Colors.primary
                onActivated: Media.toggle()
            }

            IconButton {
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\udb81\udcad"
                tint: (root.player && root.player.canGoNext)
                    ? Colors.on_surface_variant : Colors.outline
                onActivated: {
                    if (root.player && root.player.canGoNext)
                        root.player.next();
                }
            }
        }
    }
}
