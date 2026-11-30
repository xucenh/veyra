import QtQuick
import Quickshell.Services.Mpris
import Quickshell.Widgets
import qs.services
import qs.components.Networking

// Host content inside PopupHost (not a window): stateless, no activation
// hooks; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    function focusFirst() {
    }

    readonly property int padding: 16
    readonly property int gap: 12

    readonly property var player: Media.active
    // Hold a position ref only while on screen (ticker runs only then).
    property bool _posHeld: false
    function _syncPosRef(wanted) {
        if (wanted === _posHeld) return;
        _posHeld = wanted;
        if (wanted) Media.addPositionRef();
        else Media.removePositionRef();
    }
    onActiveChanged: _syncPosRef(active)
    Component.onCompleted: _syncPosRef(active)
    Component.onDestruction: _syncPosRef(false)
    readonly property bool seekable: player !== null
        && player.canSeek && player.positionSupported && player.lengthSupported
        && player.length > 0

    property real contentWidth: 340
    property real contentHeight: layout.implicitHeight + root.padding * 2

    function loopGlyph() {
        if (!player || !player.loopSupported)
            return "\udb81\udc57";
        if (player.loopState === MprisLoopState.Track)
            return "\udb81\udc58";
        if (player.loopState === MprisLoopState.Playlist)
            return "\udb81\udc56";
        return "\udb81\udc57";
    }

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap
        height: Math.max(implicitHeight, 0)

        // Focus holder (no input field here): gives the window a focus target
        // so Esc reaches us and closes the host.
        Item {
            width: parent.width
            height: 0
            focus: root.active
            Keys.onEscapePressed: root.host.close()
        }

        Row {
            width: layout.width
            spacing: 12

            ClippingRectangle {
                id: art
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(root.barHeight * 2.2)
                height: width
                radius: Radii.fixed(16)
                color: Settings.innerSurface(Colors.surface_container_highest)

                Text {
                    anchors.centerIn: parent
                    visible: Media.artUrl === ""
                    text: "\u{f075a}"
                    color: Colors.on_surface_variant
                    font.family: Fonts.icons
                    font.pixelSize: Math.round(root.barHeight * 0.85 * Settings.fontScale)
                }

                Image {
                    anchors.fill: parent
                    visible: Media.artUrl !== ""
                    source: Media.artUrl
                    fillMode: Image.PreserveAspectCrop
                    smooth: true
                    // Same as the bar tile: never decode album art natively.
                    sourceSize.width: Math.max(1, Math.round(width))
                    sourceSize.height: Math.max(1, Math.round(height))
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - art.width - 12
                spacing: 4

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
                    visible: Media.hasTrack
                    text: Media.artist
              color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                    elide: Text.ElideRight
                }

                Text {
                    width: parent.width
                    visible: Media.hasTrack && Media.album !==""
                    text: Media.album
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.28 * Settings.fontScale)
                    elide: Text.ElideRight
                }

                Text {
                    width: parent.width
                    visible: player !== null
                    text: player ? (player.identity || player.dbusName) : ""
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.28 * Settings.fontScale)
                    elide: Text.ElideRight
                }
            }
        }

        SliderRow {
            width: layout.width
            barHeight: root.barHeight
            glyph: ""
            label: ""
            valueText: root.seekable
                ? Media.fmt(Media.position) + " / " + Media.fmt(Media.length) : ""
            from: 0
            to: root.seekable ? Media.length : 1
            value: root.seekable ? Media.position : 0
            onMoved: v => Media.seekTo(v)
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 8

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f074}"
                tint: (player && player.shuffleSupported && player.shuffle)
                    ? Colors.primary : Colors.on_surface_variant
                onActivated: {
                    if (player && player.canControl && player.shuffleSupported)
                        player.shuffle = !player.shuffle;
                }
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                iconSource: Media.prevIcon
                tint: (player && player.canGoPrevious)
                    ? Colors.on_surface_variant : Colors.outline
                onActivated: {
                    if (player) Media.previous();
                }
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                sizeFactor: 1.4
                iconSource: Media.isPlaying ? Media.pauseIcon : Media.resumeIcon
                tint: Colors.primary
                onActivated: Media.toggle()
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                iconSource: Media.nextIcon
                tint: (player && player.canGoNext)
                    ? Colors.on_surface_variant : Colors.outline
                onActivated: {
                    if (player && player.canGoNext)
                        player.next();
                }
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: root.loopGlyph()
                tint: (player && player.loopSupported && player.loopState !== MprisLoopState.None)
                    ? Colors.primary : Colors.on_surface_variant
                onActivated: Media.cycleLoop()
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                sizeFactor: 1.2
                glyph: "\u{f04d}"
                tint: Colors.on_surface_variant
                onActivated: Media.stop()
            }
        }
    }
}
