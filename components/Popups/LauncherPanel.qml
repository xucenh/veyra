import QtQuick
import Quickshell
import qs.services
import qs.components.Launcher

// Application launcher. Same shape as the wallpaper picker: a PopupBase that
// slides down from the centre of the bar.
//
// Two modes:
//   "search" (default) — the text field has focus; type to filter, arrow keys
//                        move the selection, Enter launches, Esc → "select".
//   "select"           — vim keys: j/k move, Enter launches, / back to search,
//                        Esc or Ctrl+C closes.
// The selection is always valid in both modes (first item by default).
PopupBase {
    id: root

    readonly property int padding: 12
    readonly property int gap: 10
    readonly property int maxListHeight: Math.round(barHeight * 9)

    property string mode: "search"
    readonly property bool searching: mode === "search"

    contentWidth: 520
    contentHeight: column.implicitHeight + padding * 2

    // Requested palette: surface panel, primary selection, on_primary text.
    contentColor: Colors.surface

    onIsOpenChanged: {
        if (!isOpen)
            return;
        // Fresh query + first item selected every time it opens.
        Launcher.reset();
        searchField.text = "";
        mode = "search";
        // Focus must be requested after the layer surface is mapped and focus
        // has been granted by the compositor; synchronous forceActiveFocus on
        // open lands on nothing and keystrokes go to the previous window.
        Qt.callLater(() => {
            keys.forceActiveFocus();
            searchField.forceActiveFocus();
        });
    }

    function selectRelative(delta) {
        Launcher.move(delta);
    }

    function launchCurrent() {
        Launcher.launch();
        close();
    }

    // Shared handler: attached to the zero-height `keys` item (used in select
    // mode) and to the text field (used in search mode), because an unhandled
    // key in a focused TextInput propagates to its *parents*, not to siblings.
    function handleKey(event) {
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;

        if (ctrl && shift && event.key === Qt.Key_C) {
            // Ctrl+Shift+C -> paste the clipboard into the search box.
            const text = Quickshell.clipboardText || "";
            searchField.text = text;   // triggers Launcher.setQuery via onTextChanged
            root.mode = "search";
            searchField.forceActiveFocus();
            event.accepted = true;
        } else if (ctrl && event.key === Qt.Key_C) {
            root.close();
            event.accepted = true;
        } else if (event.key === Qt.Key_Escape) {
            if (root.searching) {
                root.mode = "select";
                keys.forceActiveFocus();
            } else {
                root.close();
            }
            event.accepted = true;
        } else if ((event.key === Qt.Key_Slash || event.key === Qt.Key_I) && !root.searching) {
            root.mode = "search";
            searchField.forceActiveFocus();
            event.accepted = true;
        } else if (event.key === Qt.Key_J && !root.searching) {
            root.selectRelative(1);
            event.accepted = true;
        } else if (event.key === Qt.Key_K && !root.searching) {
            root.selectRelative(-1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Down) {
            root.selectRelative(1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Up) {
            root.selectRelative(-1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.launchCurrent();
            event.accepted = true;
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

        // Key handling lives on a zero-height item so it works no matter which
        // child currently owns focus.
        Item {
            id: keys
            width: parent.width
            height: 0
            focus: root.isOpen
            Keys.onPressed: event => root.handleKey(event)
        }

        Rectangle {
            width: parent.width
            height: Math.round(root.barHeight * 1.05)
            radius: height / 2
            color: Colors.surface_container_high
            border.width: root.searching ? 1 : 0
            border.color: Colors.primary

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                visible: searchField.text.length === 0
                text: root.searching ? "search applications…" : "press / to search"
                color: Colors.on_surface_variant
                font.pixelSize: Math.round(root.barHeight * 0.38)
            }

            TextInput {
                id: searchField
                anchors.left: parent.left
                anchors.right: countLabel.left
                anchors.leftMargin: 16
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                focus: root.searching
                color: Colors.on_surface
                font.pixelSize: Math.round(root.barHeight * 0.42)
                selectionColor: Colors.primary
                selectedTextColor: Colors.on_primary
                clip: true
                onTextChanged: Launcher.setQuery(text)
                Keys.onPressed: event => root.handleKey(event)
            }

            Text {
                id: countLabel
                anchors.right: parent.right
                anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                text: Launcher.count > 0
                    ? (Launcher.selectedIndex + 1) + " / " + Launcher.count : ""
                color: Colors.on_surface_variant
                font.pixelSize: Math.round(root.barHeight * 0.34)
            }
        }

        ListView {
            id: list
            width: parent.width
            height: Launcher.count === 0
                ? 0
                : Math.min(Launcher.count * rowHeight, root.maxListHeight)
            clip: true
            spacing: 2
            model: Launcher.results
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            currentIndex: Launcher.selectedIndex
            cacheBuffer: rowHeight * 4
            onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

            readonly property int rowHeight: Math.round(root.barHeight * 1.1)

            delegate: LauncherRow {
                required property var modelData
                required property int index

                width: list.width
                height: list.rowHeight
                entry: modelData
                selected: index === Launcher.selectedIndex

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: Launcher.select(index)
                    onClicked: root.launchCurrent()
                }
            }
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: Launcher.count === 0
            text: Launcher.filtering ? "searching…" : "no applications found"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.34)
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.searching
                ? "↑/↓ select · enter launch · esc vim mode · ctrl+shift+c paste"
                : "j/k select · enter launch · / or i search · esc close · ctrl+c close"
            color: Colors.on_surface_variant
            font.pixelSize: Math.round(root.barHeight * 0.3)
        }
    }
}
