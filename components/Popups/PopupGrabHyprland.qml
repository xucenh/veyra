import QtQuick
import Quickshell.Hyprland

// Hyprland focus grab for PopupBase. Loaded through a string-URL Loader in
// PopupBase (never a static import), so a niri session does not compile or
// load the Hyprland plugin at all.
//
// The grab takes keyboard focus for the popup surface and emits `cleared`
// when the compositor drops it (click outside, other window focused), which
// PopupBase turns into close().
Item {
    id: root

    // Plain props: a Loader.source component cannot be seeded with required
    // properties, so PopupBase binds these after load.
    property var window: null
    property bool active: false

    signal cleared()

    HyprlandFocusGrab {
        windows: root.window ? [root.window] : []
        active: root.active
        onCleared: root.cleared()
    }
}
