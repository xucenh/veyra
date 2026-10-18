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

    // Output name hosting the OPEN shared-host panel ("" = none). Set/cleared
    // by PopupHost itself. `current` cannot be used for this: it stays "" for
    // panels opened by clicking a bar item (only IPC toggles set it), while
    // every open path must tell the other outputs to start dismissing.
    property string openScreen: ""
    readonly property bool anyOpen: root.openScreen !== ""

    // Dismissal requested from OUTSIDE the host: a click on another output's
    // DismissCatcher (niri has no focus grab, so nothing else would close the
    // panel). shell.qml answers it by closing every open host. A signal (not a
    // flag) so repeated clicks always arrive.
    signal closeRequested()

    function requestClose(): void {
        root.closeRequested();
    }

    function toggle(name: string): void {
        root.openX = -1;
        root.current = root.current === name ? "" : name;
    }

    function toggleAt(name: string, x: real): void {
        root.openX = x;
        root.current = root.current === name ? "" : name;
    }
}
