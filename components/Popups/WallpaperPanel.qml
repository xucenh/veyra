import QtQuick
import qs.services
import qs.components.Wallpaper

// Host content inside PopupHost (not a window): activation, focus and close
// are driven by the host; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    readonly property int padding: 18
    readonly property int gap: 14
    readonly property real tileW: Math.round(barHeight * 4.4)
    readonly property real tileH: Math.round(tileW * 9 / 16)
    readonly property real step: tileW * 1.12 + 14
    readonly property real viewportW: step * 4

    property bool searching: false
    property real wheelAccum: 0

    property real contentWidth: Math.round(viewportW + padding * 2)
    property real contentHeight: column.implicitHeight + padding * 2

    function signedDelta(i) {
        const n = Wallpapers.count;
        if (n === 0)
            return 0;
        let d = i - Wallpapers.selectedIndex;
        if (d > n / 2)
            d -= n;
        if (d < -n / 2)
            d += n;
        return d;
    }

    function move(delta) {
        const n = Wallpapers.count;
        if (n === 0)
            return;
        Wallpapers.selectedIndex = ((Wallpapers.selectedIndex + delta) % n + n) % n;
    }

    function jumpToMatch(text) {
        if (!text)
            return;
        const q = text.toLowerCase();
        for (let i = 0; i < Wallpapers.count; i++) {
            if (Wallpapers.wallpapers[i].name.toLowerCase().indexOf(q) >= 0) {
                Wallpapers.selectedIndex = i;
                return;
            }
        }
    }

    function applyCurrent() {
        const w = Wallpapers.wallpapers[Wallpapers.selectedIndex];
        if (w)
            Wallpapers.apply(w.orig);
        root.host.close();
    }

    function searchKey(event) {
        if (event.key === Qt.Key_Escape) {
            root.searching = false;
            searchField.text = "";
            keys.forceActiveFocus();
            event.accepted = true;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.applyCurrent();
            event.accepted = true;
        }
    }

    // Release the list after the close fade (PopupHost fades 150ms), so the
    // carousel does not empty mid-fade. Cancelled if the panel reopens.
    onActiveChanged: {
        if (active) {
            releaseTimer.stop();
            searching = false;
            searchField.text = "";
            Wallpapers.scan();
        } else {
            releaseTimer.restart();
        }
    }

    Timer {
        id: releaseTimer
        interval: Settings.animationsEnabled ? 200 : 0
        onTriggered: Wallpapers.release()
    }

    // Called by the host one tick after the surface is mapped and focused.
    function focusFirst() {
        keys.forceActiveFocus();
    }

    Column {
        id: column
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap
        height: Math.max(implicitHeight, 0)

        Item {
            id: keys
            width: parent.width
            height: 0
            focus: root.active

            Keys.onPressed: event => {
                if (event.key === Qt.Key_H) {
                    root.move(-1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_L) {
                    root.move(1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.applyCurrent();
                    event.accepted = true;
                } else if (event.key === Qt.Key_Slash || event.key === Qt.Key_I) {
                    root.searching = true;
                    searchField.focusInput();
                    event.accepted = true;
                }
            }
        }

        SearchField {
            id: searchField
            barHeight: root.barHeight
            active: root.searching && root.active
            idlePlaceholder: "press / to search"
            activePlaceholder: "type to search\u2026"
            countText: Wallpapers.count > 0 ? (Wallpapers.selectedIndex + 1) + " / " + Wallpapers.count : ""
            onEdited: query => root.jumpToMatch(query)
            onKeyPressed: event => root.searchKey(event)
            onFocusGained: root.searching = true
        }

        Item {
            id: viewport
            width: root.viewportW
            height: root.tileH * 1.2 + 16
            anchors.horizontalCenter: parent.horizontalCenter
            clip: true

            // Horizontal (and vertical) wheel navigates the carousel:
            // scroll right / down = next, left / up = previous. angleDelta
            // accumulates to one step per notch (120 = 15deg); smooth
            // trackpads fall back to pixelDelta.
            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    const dx = event.angleDelta.x, dy = event.angleDelta.y;
                    let step;
                    if (dx !== 0 || dy !== 0)
                        step = Math.abs(dx) >= Math.abs(dy) ? dx : -dy;
                    else {
                        // Smooth trackpads report pixels instead of notches.
                        const px = event.pixelDelta.x, py = event.pixelDelta.y;
                        step = (Math.abs(px) >= Math.abs(py) ? px : -py) * 5;
                    }
                    root.wheelAccum += step;
                    if (Math.abs(root.wheelAccum) >= 120) {
                        root.move(root.wheelAccum > 0 ? 1 : -1);
                        root.wheelAccum = 0;
                    }
                    event.accepted = true;
                }
            }

            // Lazy: delegates + thumbnail images exist only while the panel
            // is active; closing destroys them (see releaseTimer).
            Loader {
                anchors.fill: parent
                active: root.active
                sourceComponent: Component {
                    Repeater {
                        model: Wallpapers.wallpapers

                        delegate: Item {
                            id: cell
                            required property var modelData
                            required property int index

                            readonly property int delta: root.signedDelta(index)
                            readonly property bool isSelected: delta === 0

                            width: root.tileW
                            height: root.tileH
                            visible: Math.abs(delta) <= 2
                            x: viewport.width / 2 + delta * root.step - width / 2
                            y: viewport.height / 2 - height / 2
                            scale: isSelected ? 1.2 : 1.0
                            z: 10 - Math.abs(delta)

                            Behavior on x {
                                enabled: Settings.animationsEnabled
                                NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                enabled: Settings.animationsEnabled
                                NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                            }

                            WallpaperTile {
                                anchors.fill: parent
                                source: Wallpapers.fileUrl(cell.modelData.thumb)
                                selected: cell.isSelected
                            }

                            MouseArea {
                                anchors.fill: parent
                                enabled: Math.abs(cell.delta) <= 2
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (cell.isSelected)
                                        root.applyCurrent();
                                    else
                                        Wallpapers.selectedIndex = cell.index;
                                }
                            }
                        }
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: Wallpapers.count === 0
                text: Wallpapers.scanning ? "loading wallpapers…" : "no wallpapers found"
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
            }
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: Wallpapers.count > 0
                ? Wallpapers.wallpapers[Wallpapers.selectedIndex].name : ""
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
            font.bold: true
            elide: Text.ElideMiddle
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "h / l / scroll navigate   ·   enter set   ·   / search   ·   esc close"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
        }
    }
}
