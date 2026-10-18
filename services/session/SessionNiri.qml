import QtQuick
import Quickshell
import Niri

// Niri session backend for `Session.ops`. Loaded ONLY under a niri session
// (Session.qml's string-URL Loader), so the `Niri` QML module and its plugin
// are never loaded in a Hyprland session.
//
// Owns ONE `Niri` connection for the shell-wide bits: focused output, keyboard
// layout and the plain window-key lookup used by Launcher/NotificationEntry.
// The bar's Taskbar and Workspaces backends keep their own connections (their
// data models are per-bar and self-contained).
Item {
    id: root

    // Bumped on every niri model/event change so bindings that read model ROWS
    // re-evaluate: `WorkspaceModel.get(i)` results are NOT observable, and a
    // binding with no dependency on a changed property is NEVER re-evaluated
    // again — `focusedOutputName` used to freeze at its startup value. Same
    // contract as the bar backends' `stateRevision`.
    property int revision: 0

    function bump(): void {
        root.revision++;
    }

    Niri {
        id: niri

        Component.onCompleted: connect()

        onConnected: retryTimer.stop()
        onDisconnected: retryTimer.restart()
        onErrorOccurred: (error) => {
            console.log("niri: " + error);
            retryTimer.restart();
        }

        onRawEventReceived: (event) => {
            // Outputs changed (hotplug / config): Displays re-reads on this.
            const keys = Object.keys(event || {});
            if (keys.length > 0 && keys[0].indexOf("Output") === 0)
                root.monitorsChanged(true);
            // The plugin emits events BEFORE it updates its models, so the
            // rebuild is deferred (and coalesced) instead of reading stale rows.
            Qt.callLater(root.bump);
        }
    }

    // Model-driven changes (workspace added/removed, connection) land directly;
    // focus/activation changes arrive as raw events above. `dataChanged` is
    // deliberately NOT hooked: its QModelIndex args do not marshal in QML.
    Connections {
        target: niri.workspaces

        function onCountChanged() {
            root.bump();
        }
    }

    Connections {
        target: niri

        function onConnected() {
            root.bump();
        }
    }

    // Single-shot retry, cancelled on success and on destruction (the Loader
    // destroys this whole backend on a session swap).
    Timer {
        id: retryTimer
        interval: 1500
        repeat: false
        onTriggered: niri.connect()
    }

    Component.onDestruction: retryTimer.stop()

    // ---- focus / monitors --------------------------------------------------

    // niri has no "focused output" property: the focused workspace carries it.
    // `root.revision` is a real dependency so this re-evaluates on every niri
    // event (see above) — otherwise it kept reporting the output that happened
    // to be focused when the shell started.
    readonly property string focusedOutputName: {
        root.revision;
        const model = niri.workspaces;
        if (!model)
            return "";
        for (let i = 0; i < model.count; i++) {
            const ws = model.get(i);
            if (ws && ws.isFocused)
                return String(ws.output || "");
        }
        return "";
    }

    // Niri reports a single output-set change event; callers treat it as an
    // addition so known rows may auto-apply after a hotplug.
    signal monitorsChanged(added: bool)

    // Output name / buffer scale for a quickshell screen: niri output names
    // ARE the wl_output names quickshell reports, so both come off the screen.
    function outputNameFor(screen: var): string {
        return screen ? String(screen.name) : "";
    }

    function outputScaleFor(screen: var): real {
        return screen && screen.devicePixelRatio ? screen.devicePixelRatio : 1;
    }

    // ---- keyboard layout ---------------------------------------------------

    // Raw layout name as configured for the compositor ("English (US)" …).
    readonly property string keyboardLayoutName: niri.keyboardLayouts ? String(niri.keyboardLayouts.currentName || "") : ""

    function cycleLayout(): void {
        const result = niri.switchKeyboardLayoutNext();
        if (result && !result.ok)
            console.log("niri: switch keyboard layout failed: " + result.error);
    }

    // ---- windows -----------------------------------------------------------

    // Opaque keys (niri window ids as strings) of every window whose appId
    // matches one of `names` (already-lowercased candidates). Plain strings
    // only — never the plugin's Window QObjects.
    function windowKeys(names: var): var {
        const out = [];
        const cands = names || [];
        const model = niri.windows;
        if (cands.length === 0 || !model || typeof model.get !== "function")
            return out;
        for (let i = 0; i < model.count; i++) {
            const w = model.get(i);
            if (!w)
                continue;
            const appId = String(w.appId || "").toLowerCase();
            if (appId === "")
                continue;
            const key = String(w.id);
            if (cands.indexOf(appId) !== -1 && out.indexOf(key) === -1)
                out.push(key);
        }
        return out;
    }

    function focusByNames(names: var): bool {
        const keys = root.windowKeys(names);
        if (keys.length === 0)
            return false;
        root.focusKey(keys[0]);
        return true;
    }

    function focusKey(key: string): void {
        if (key === "")
            return;
        const result = niri.focusWindow(Number(key));
        if (result && !result.ok)
            console.log("niri: focus window failed: " + result.error);
    }

    // niri pushes window/layout changes as events, so there is no equivalent of
    // Hyprland's explicit refresh (the `taskbar layoutsync` IPC is Hyprland-only
    // and must never be required here).
    function refreshWindows(): void {
    }
}
