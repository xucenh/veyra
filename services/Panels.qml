pragma Singleton

import QtQuick
import Quickshell

// Single source of truth for the shared popup host (one PopupHost per bar).
// `current` is the shown panel ("" = none); shell.qml routes changes to the
// focused bar's host, which swaps content inside its single surface.
// `openX` carries an explicit window-local center point for openAt-style
// opens (control center under the cursor); plain toggles reset it to -1.
Singleton {
    id: root

    property string current: ""
    property real openX: -1

    function toggle(name: string): void {
        root.openX = -1;
        root.current = root.current === name ? "" : name;
    }

    function toggleAt(name: string, x: real): void {
        root.openX = x;
        root.current = root.current === name ? "" : name;
    }
}
