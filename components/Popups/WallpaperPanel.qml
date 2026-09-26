import QtQuick
import qs.services
import qs.components.Wallpaper

PopupBase {
    id: root

    readonly property int padding: 18
    readonly property int gap: 14
    readonly property real tileW: Math.round(barHeight * 4.4)
    readonly property real tileH: Math.round(tileW * 9 / 16)
    readonly property real step: tileW * 1.12 + 14
    readonly property real viewportW: step * 4

    property bool searching: false

    contentWidth: Math.round(viewportW + padding * 2)
    contentHeight: column.implicitHeight + padding * 2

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
        close();
    }

    onIsOpenChanged: {
        if (isOpen) {
            searching = false;
            searchInput.text = "";
            Wallpapers.scan();
            keys.forceActiveFocus();
        }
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
            focus: root.isOpen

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
                } else if (event.key === Qt.Key_Slash) {
                    root.searching = true;
                    searchInput.forceActiveFocus();
                    event.accepted = true;
                }
            }
        }

        Rectangle {
            width: parent.width
            height: Math.round(root.barHeight * 0.95)
            radius: height / 2
            color: Colors.surface_container_high
            border.width: root.searching ? 1 : 0
            border.color: Colors.primary

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                visible: searchInput.text.length === 0
                text: root.searching ? "type to search…" : "press / to search"
                color: Colors.on_surface_variant
                font.pixelSize: Math.round(root.barHeight * 0.38)
            }

            TextInput {
                id: searchInput
                anchors.left: parent.left
                anchors.right: countLabel.left
                anchors.leftMargin: 14
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                focus: root.searching
                color: Colors.on_surface
                font.pixelSize: Math.round(root.barHeight * 0.42)
                selectionColor: Colors.primary
                selectedTextColor: Colors.on_primary
                clip: true
                onTextChanged: root.jumpToMatch(text)

                Keys.onEscapePressed: {
                    root.searching = false;
                    searchInput.text = "";
                    keys.forceActiveFocus();
                }
                Keys.onReturnPressed: root.applyCurrent()
                Keys.onEnterPressed: root.applyCurrent()
            }

            Text {
                id: countLabel
                anchors.right: parent.right
                anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                text: Wallpapers.count > 0
                    ? (Wallpapers.selectedIndex + 1) + " / " + Wallpapers.count : ""
                color: Colors.on_surface_variant
                font.pixelSize: Math.round(root.barHeight * 0.34)
            }
        }

        Item {
            id: viewport
            width: root.viewportW
            height: root.tileH * 1.2 + 16
            anchors.horizontalCenter: parent.horizontalCenter
            clip: true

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
                        NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                    }
                    Behavior on scale {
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

            Text {
                anchors.centerIn: parent
                visible: Wallpapers.count === 0
                text: Wallpapers.scanning ? "loading wallpapers…" : "no wallpapers found"
                color: Colors.on_surface_variant
                font.pixelSize: Math.round(root.barHeight * 0.36)
            }
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: Wallpapers.count > 0
                ? Wallpapers.wallpapers[Wallpapers.selectedIndex].name : ""
            color: Colors.on_surface
            font.pixelSize: Math.round(root.barHeight * 0.4)
            font.bold: true
            elide: Text.ElideMiddle
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "h / l navigate   ·   enter set   ·   / search   ·   esc close"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.3)
        }
    }
}
