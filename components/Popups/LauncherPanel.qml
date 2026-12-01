import QtQuick
import Quickshell
import qs.services
import qs.components.Launcher
import qs.components.Lists

// Application launcher. Same shape as the wallpaper picker: a PopupBase that
// slides down from the centre of the bar.
//
// Two modes:
//   "search" (default) — the text field has focus; type to filter, arrow keys
//                        move the selection, Enter launches, Esc → "select".
//   "select"           — vim keys: j/k move, Enter launches, / back to search,
//                        Esc or Ctrl+C closes.
// The selection is always valid in both modes (first item by default).
// Host content inside PopupHost (not a window): activation, focus and close
// are driven by the host; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    readonly property int padding: 12
    readonly property int gap: 10
    readonly property int maxListHeight: Math.round(barHeight * 9)

    property string mode: "search"
    readonly property bool searching: mode === "search"

    property real contentWidth: 520
    property real contentHeight: column.implicitHeight + padding * 2

    onActiveChanged: {
        if (!active) {
            // Drop the result rows after the close fade (see Launcher.release).
            Launcher.panelOpen = false;
            releaseTimer.restart();
            return;
        }
        releaseTimer.stop();
        // First open does the deferred boot work (index build, sqlite usage)
        // before the list is reset, so the opening list is already ranked.
        Launcher.ensureReady();
        Launcher.panelOpen = true;
        // One status read per open: the bypass chips and row markers only exist
        // while the tunnel is up, and nothing re-reads state while the panel is
        // closed.
        Mullvad.refresh();
        // Fresh query + first item selected every time it opens.
        Launcher.reset();
        searchField.text = "";
        mode = "search";
    }

    // Runs after the close fade (PopupHost fades 150ms); cancelled on reopen.
    Timer {
        id: releaseTimer
        interval: Settings.animationsEnabled ? 200 : 0
        onTriggered: Launcher.release()
    }

    // Called by the host one tick after the surface is mapped and focused.
    function focusFirst() {
        keys.forceActiveFocus();
        searchField.focusInput();
    }

    function selectRelative(delta) {
        Launcher.move(delta);
    }

    function launchCurrent(bypass) {
        if (bypass)
            Launcher.bypassOnce = true;
        Launcher.launch();
        root.host.close();
    }

    // Shared handler: attached to the zero-height `keys` item (used in select
    // mode) and to the text field (used in search mode), because an unhandled
    // key in a focused TextInput propagates to its *parents*, not to siblings.
    function handleKey(event) {
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;

        // The rows show the bypass marker while ctrl is down: ctrl+enter is the
        // "start this one outside the tunnel" gesture.
        if (ctrl !== Launcher.ctrlHeld)
            Launcher.ctrlHeld = ctrl;

        if (ctrl && shift && event.key === Qt.Key_C) {
            // Ctrl+Shift+C -> paste the clipboard into the search box.
            const text = Quickshell.clipboardText || "";
            searchField.text = text;   // triggers Launcher.setQuery via onTextChanged
            root.mode = "search";
            searchField.focusInput();
            event.accepted = true;
        } else if (ctrl && event.key === Qt.Key_C) {
            root.host.close();
            event.accepted = true;
        } else if (ctrl && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            // Ctrl+Enter: launch the selection outside the VPN (one launch only;
            // permanent rules live in the mullvad panel's bypass tab).
            root.launchCurrent(true);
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

        // Mullvad split tunneling: a modifier alone raises no key event of its
        // own, so the "ctrl held" hint is cleared from the release of the
        // control key. Attached here (an ANCESTOR of both focusables) because
        // unhandled keys bubble up the parents, never to siblings.
        Keys.onReleased: event => {
            if (event.key === Qt.Key_Control)
                Launcher.ctrlHeld = false;
        }

        // Key handling lives on a zero-height item so it works no matter which
        // child currently owns focus.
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
            activePlaceholder: "search applications\u2026"
            countText: Launcher.count > 0 ? (Launcher.selectedIndex + 1) + " / " + Launcher.count : ""
            onEdited: query => Launcher.setQuery(query)
            onKeyPressed: event => root.handleKey(event)
            onFocusGained: root.mode = "search"
        }

        PillList {
            id: list
            width: parent.width
            height: list.fittedHeight
            rowH: Math.round(root.barHeight * 1.1)
            maxHeight: root.maxListHeight
            filtering: Launcher.filtering
            model: Launcher.results
            currentIndex: Launcher.selectedIndex
            cacheBuffer: rowH * 4

            delegate: LauncherRow {
                required property var modelData
                required property int index

                width: list.width
                height: list.rowH
                entry: modelData
                selected: index === Launcher.selectedIndex

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: list.hoverIndex = index
                    onExited: {
                        if (list.hoverIndex === index)
                            list.hoverIndex = -1;
                    }
                    // Clicking a row launches THAT row: move the selection to
                    // it first, since launchCurrent() launches the selection.
                    onClicked: {
                        Launcher.select(index);
                        root.launchCurrent();
                    }
                }
            }
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: Launcher.count === 0
            text: Launcher.filtering ? "searching…" : "no applications found"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.searching
                ? "↑/↓ select · enter launch · esc vim mode · ctrl+shift+c paste"
                : "j/k select · enter launch · / or i search · esc close · ctrl+c close"
      color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
        }
    }
}
