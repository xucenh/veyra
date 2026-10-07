import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.components.Clipboard

// Clipboard history browser. Left pane = list of captured items (newest first),
// right pane = preview of the selected item (scrollable text, or the image).
// Search + select modes mirror LauncherPanel (see handleKey). No header
// buttons: y (select mode) or Enter copies the selection.
// Host content inside PopupHost (not a window): activation, focus and close
// are driven by the host; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    readonly property int padding: 14
    readonly property int gap: 12
    readonly property int maxListHeight: Math.round(barHeight * 9)
    readonly property int listWidth: 250

    readonly property var sel: Clipboard.selected

    property string mode: "search"
    readonly property bool searching: mode === "search"

    property real contentWidth: 640
    property real contentHeight: column.implicitHeight + padding * 2

    // Full text of the selected item, read synchronously from the cache file.
    // Plain property assigned imperatively (NOT a binding): `FileView.text()`
    // with blockLoading forces a load, which emits `loaded`, and a binding here
    // would re-enter itself through that signal (binding loop).
    property string previewText: ""

    onActiveChanged: {
        if (!active)
            return;
        Clipboard.reset();
        searchField.text = "";
        mode = "search";
        root.refreshPreview();
    }

    // Called by the host one tick after the surface is mapped and focused.
    function focusFirst() {
        keys.forceActiveFocus();
        searchField.focusInput();
    }

    Connections {
        target: Clipboard
        function onHistoryChanged() {
            if (root.active)
                root.refreshPreview();
        }
        function onSelectedIndexChanged() {
            if (root.active)
                root.refreshPreview();
        }
    }

    function refreshPreview() {
        if (!root.active)
            return;
        const s = root.sel;
        if (s && s.ctype === "text") {
            previewFile.path = s.path; // text lands via onLoaded below
        } else {
            previewFile.path = "";
            root.previewText = "";
        }
    }

    function copyCurrent() {
        Clipboard.copySelected();
        root.host.close();
    }

    // Search + select modes mirror LauncherPanel: typing filters in search
    // mode; Esc drops to select mode (j/k/g/G/y), / or i returns to search.
    function handleKey(event) {
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;

        if (ctrl && event.key === Qt.Key_C) {
            root.host.close();
            event.accepted = true;
        } else if (event.key === Qt.Key_Escape) {
            if (root.searching) {
                root.mode = "select";
                keys.forceActiveFocus();
            } else {
                root.host.close();
            }
            event.accepted = true;
        } else if ((event.key === Qt.Key_Slash || event.key === Qt.Key_I) && !root.searching) {
            root.mode = "search";
            searchField.focusInput();
            event.accepted = true;
        } else if (event.key === Qt.Key_J && !root.searching) {
            Clipboard.move(1);
            event.accepted = true;
        } else if (event.key === Qt.Key_K && !root.searching) {
            Clipboard.move(-1);
            event.accepted = true;
        } else if (event.key === Qt.Key_G && !root.searching) {
            if ((event.modifiers & Qt.ShiftModifier) !== 0)
                Clipboard.select(Clipboard.count - 1);
            else
                Clipboard.selectFirst();
            event.accepted = true;
        } else if (event.key === Qt.Key_Y && !root.searching) {
            root.copyCurrent();
            event.accepted = true;
        } else if (event.key === Qt.Key_Down) {
            Clipboard.move(1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Up) {
            Clipboard.move(-1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.copyCurrent();
            event.accepted = true;
        }
    }

    FileView {
        id: previewFile
        blockLoading: true
        onLoaded: root.previewText = previewFile.text()
    }

    Column {
        id: column
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap

        Item {
            id: keys
            width: parent.width
            height: 0
            focus: root.active
            Keys.onPressed: event => root.handleKey(event)
        }

        SearchField {
            id: searchField
            barHeight: root.barHeight
            active: root.searching
            idlePlaceholder: "press / to search"
            activePlaceholder: "search clipboard…"
            countText: Clipboard.count > 0 ? (Clipboard.selectedIndex + 1) + " / " + Clipboard.count : ""
            onEdited: query => {
                Clipboard.setQuery(query);
                root.refreshPreview();
            }
            onKeyPressed: event => root.handleKey(event)
            onFocusGained: root.mode = "search"
        }

        // ── Body: list (left) + preview (right) ──────────────────────────
        Row {
            id: body
            width: column.width
            height: root.maxListHeight
            spacing: root.gap

            // List pane
            Rectangle {
                width: root.listWidth
                height: parent.height
                radius: 20
                color: Colors.surface_container_low

                ListView {
                    id: list
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    spacing: 2
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: contentHeight > height
                    currentIndex: Clipboard.selectedIndex
                    onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

                    model: ScriptModel {
                        values: Clipboard.filtered
                    }

                    delegate: ClipboardRow {
                        required property var modelData
                        required property int index

                        width: list.width
                        height: 40
                        entry: modelData
                        selected: index === Clipboard.selectedIndex

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: Clipboard.select(index)
                            onClicked: Clipboard.select(index)
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: Clipboard.count === 0
                    text: Clipboard.loading ? "loading…" : (Clipboard.query === "" ? "clipboard is empty" : "no matches found")
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                }
            }

            // Preview pane
            Rectangle {
                width: parent.width - root.listWidth - root.gap
                height: parent.height
                radius: 20
                color: Colors.surface_container_low
                clip: true

                // Text preview: scrollable, wraps, selectable.
                Flickable {
                    id: textFlick
                    anchors.fill: parent
                    anchors.margins: 12
                    visible: root.sel !== null && root.sel.ctype === "text"
                    contentWidth: width
                    contentHeight: textPreview.height
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick

                    TextEdit {
                        id: textPreview
                        width: textFlick.width
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.Wrap
                        text: root.previewText
                        color: Colors.on_surface
                        selectionColor: Colors.primary
          selectedTextColor: Colors.on_primary
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
                        // scrollbar affordance: content height drives the flic
                    }
                }

                // Image preview: fit inside the pane, no upscale past natural.
                Image {
                    id: imagePreview
                    anchors.fill: parent
                    anchors.margins: 12
                    visible: root.sel !== null && root.sel.ctype === "image"
                    source: (root.sel && root.sel.ctype === "image")
                        ? ("file://" + root.sel.path) : ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    cache: false
                    sourceSize.width: 1024
                    sourceSize.height: 1024
                }

                Text {
                    anchors.centerIn: parent
                    visible: root.sel === null
                    text: Clipboard.count === 0 ? "" : "select an item"
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                }
            }
        }

        Text {
            width: column.width
            horizontalAlignment: Text.AlignHCenter
            text: root.searching
                ? "↑/↓ select · enter copy · esc vim mode"
                : "j/k select · y copy · g/G first/last · / search · esc close"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
        }
    }
}
