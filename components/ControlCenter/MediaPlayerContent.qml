import QtQuick
import Quickshell.Widgets
import qs.services
import qs.components.Networking

// Full media player body: art, track text, seek slider and transport row.
// Embedded in the control center under the quick toggles; kept as its own
// component so the panel file stays pure layout.
//
// Sizing: `implicitHeight` is the whole body including its padding; the control
// center sizes its media card to it.
// `active` holds the MPRIS position ref for the seek slider: set it while the
// body is on screen and clear it when the host closes.
Item {
    id: root

    required property int barHeight
    property bool active: false

    // Compact rhythm: the control center fixes this body's height to the
    // toggle grid, so the art absorbs the leftover space (see artSize).
    readonly property int padding: Math.round(root.barHeight * 0.28)
    readonly property int gap: Math.round(root.barHeight * 0.17)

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

    implicitHeight: layout.implicitHeight + root.padding * 2

    // Flexible element: the art takes whatever the text row, slider and
    // transport leave from the host-assigned height, capped at its old size.
    // At the control center's grid height this lands at ~2x barHeight.
    readonly property int artSize: {
        const fixed = root.padding * 2 + root.gap * 2
            + sliderRow.implicitHeight + controlsRow.implicitHeight;
        return Math.max(0, Math.min(Math.round(root.barHeight * 2.2),
                                    Math.round(root.height - fixed)));
    }

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap
        height: Math.max(implicitHeight, 0)

        Row {
            width: layout.width
            spacing: 12

            ClippingRectangle {
                id: art
                anchors.verticalCenter: parent.verticalCenter
                width: root.artSize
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
            id: sliderRow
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
            id: controlsRow
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 8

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
        }
    }
}
