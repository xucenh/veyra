import QtQuick
import qs.services

// Taskbar host: gates the per-session backend behind a string-URL Loader and
// renders the shared visuals, so a session only ever compiles ONE compositor
// module (TaskbarHyprland → Quickshell.Hyprland, TaskbarNiri → Niri). The
// strip and the shared TaskbarTip talk to this item only: plain data in,
// opaque window keys out, no compositor objects.
//
// Bar.qml reads menuKey/hoverKey/holdActive/winForKey/buttonFor off here; the
// Loader-loaded backend supplies the snapshot and the action verbs.
Item {
    id: root

    required property int barHeight
    property var screen: null

    implicitWidth: strip.contentWidth
    implicitHeight: barHeight
    width: strip.contentWidth

    // Backend verbs, forwarded so TaskbarTip never knows the session. Valid
    // only while the backend is loaded — `canFloat`/`canPin` gate the rows.
    readonly property bool canFloat: backend.item ? backend.item.canFloat : false
    readonly property bool canPin: backend.item ? backend.item.canPin : false

    function focusKey(key: string): void {
        if (backend.item)
            backend.item.focusKey(key);
    }

    function closeKey(key: string): void {
        if (backend.item)
            backend.item.closeKey(key);
    }

    function floatKey(key: string): void {
        if (backend.item)
            backend.item.floatKey(key);
    }

    function pinKey(key: string): void {
        if (backend.item)
            backend.item.pinKey(key);
    }

    Loader {
        id: backend
        // String URL, not a static component: a non-string source would make
        // the QML engine compile BOTH backends (and load both plugins).
        source: Session.isNiri ? "TaskbarNiri.qml" : "TaskbarHyprland.qml"
        onLoaded: {
            item.screen = Qt.binding(() => root.screen);
        }
    }

    TaskbarStrip {
        id: strip
        anchors.verticalCenter: parent.verticalCenter
        barHeight: root.barHeight
        windows: backend.item ? backend.item.windows : []
        canFloat: root.canFloat
        canPin: root.canPin
        onFocusRequested: (key) => root.focusKey(key)
        onCloseRequested: (key) => root.closeKey(key)
        onFloatRequested: (key) => root.floatKey(key)
        onPinRequested: (key) => root.pinKey(key)
    }

    // Exposed for Bar.qml (shared TaskbarTip snapshot + seat). hoverKey/menuKey
    // stay writable aliases: Bar clears menuKey when the tip hides.
    property alias hoverKey: strip.hoverKey
    property alias menuKey: strip.menuKey
    property alias holdActive: strip.holdActive

    // Row lookup for the shared TaskbarTip: by key, at sync time. The tip must
    // NOT read a bound hoverWin/menuWin (stale during the change handler).
    function winForKey(key: string): var {
        return key === "" ? null : strip.winForKey(key);
    }
    readonly property alias count: strip.count
    readonly property alias contentWidth: strip.contentWidth

    function buttonFor(key): var {
        return strip.buttonFor(key);
    }
}
