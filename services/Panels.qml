pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root

    property bool wallpapers: false
    property bool launcher: false

    function toggle(name: string): void {
        if (name === "wallpapers")
            root.wallpapers = !root.wallpapers;
        else if (name === "launcher")
            root.launcher = !root.launcher;
    }
}
