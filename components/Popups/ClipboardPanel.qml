import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.components.Clipboard
import qs.components.Lists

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
    // One-tick flag covering the synchronous refilter in setQuery: the pill
    // jumps instantly on keystrokes, but glides for j/k/arrows after.
    property bool refiltering: false

    property real contentWidth: 640
    property real contentHeight: column.implicitHeight + padding * 2

    // Full text of the selected item, read synchronously from the cache file.
    // Plain property assigned imperatively (NOT a binding): `FileView.text()`
    // with blockLoading forces a load, which emits `loaded`, and a binding here
    // would re-enter itself through that signal (binding loop).
    property string previewText: ""

    onActiveChanged: {
        if (!active) {
            // Memory safety (launcher pattern): drop the preview (frees any
            // decoded image) — the list model nulls itself via the binding below.
            previewFile.path = "";
            root.previewText = "";
            return;
        }
        Clipboard.reset();
        searchField.text = "";
        mode = "search";
        root.visibleLimit = root.pageSize;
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
            if (!root.active)
                return;
            root.growForSelection();
            root.refreshPreview();
        }
    }

    // Pagination: full count shown, only a 10-row window instantiated.
    // `entries`/`filtered` (plain data) stay like the launcher index; row
    // delegates die on close via `model: active ? clipModel : null`.
    readonly property int pageSize: 10
    property int visibleLimit: 10

    // Grow the window until it covers the selection (j/k/G past the edge).
    function growForSelection() {
        const need = Math.min(Clipboard.filtered.length,
            (Math.floor(Clipboard.selectedIndex / root.pageSize) + 1) * root.pageSize);
        if (need > root.visibleLimit)
            root.visibleLimit = need;
    }

    // Grow one page; re-check next tick in case the new bottom is still visible.
    function growPage() {
        if (root.visibleLimit >= Clipboard.filtered.length)
            return;
        root.visibleLimit = Math.min(Clipboard.filtered.length,
            root.visibleLimit + root.pageSize);
        Qt.callLater(() => {
            if (root.active && list.atYEnd)
                root.growPage();
        });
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
                root.host.dismiss();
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
            active: root.searching && root.active
            idlePlaceholder: "press / to search"
            activePlaceholder: "search clipboard…"
            countText: Clipboard.count > 0 ? (Clipboard.selectedIndex + 1) + " / " + Clipboard.count : ""
            onEdited: query => {
                root.refiltering = true;
                Clipboard.setQuery(query);
                root.visibleLimit = root.pageSize;
                root.refreshPreview();
                Qt.callLater(() => root.refiltering = false);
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
                radius: Radii.fixed(20)
                color: Settings.innerSurface(Colors.surface_container_low)

                ScriptModel {
                    id: clipModel
                    values: Clipboard.filtered.slice(0, root.visibleLimit)
                }

                PillList {
                    id: list
                    anchors.fill: parent
                    anchors.margins: 6
                    rowH: 40
                    // Typing refilters + resets index to 0: jump, don't glide.
                    filtering: root.refiltering
                    currentIndex: Clipboard.selectedIndex
                    // Memory safety: null model on close destroys row delegates.
                    model: root.active ? clipModel : null
                    onReachedEnd: root.growPage()

                    delegate: ClipboardRow {
                        required property var modelData
                        required property int index

                        width: list.width
                        height: list.rowH
                        entry: modelData
                        selected: index === Clipboard.selectedIndex

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: list.hoverIndex = index
                            onExited: {
                                if (list.hoverIndex === index)
                                    list.hoverIndex = -1;
                            }
                            // Clicking copies that row (and closes). The entry
                            // is passed explicitly so the action cannot depend
                            // on selection state; select() only moves the pill
                            // so the highlight matches the click before closing.
                            onClicked: {
                                Clipboard.select(index);
                                Clipboard.copyEntry(modelData);
                                root.host.close();
                            }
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
                radius: Radii.fixed(20)
                color: Settings.innerSurface(Colors.surface_container_low)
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
