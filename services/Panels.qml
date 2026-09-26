pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root

    property bool wallpapers: false

    function toggle(name: string): void {
        if (name === "wallpapers")
            root.wallpapers = !root.wallpapers;
    }
}
