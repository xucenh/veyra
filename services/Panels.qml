pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root

    property bool wallpapers: false
    property bool launcher: false
    property bool bluetooth: false
    property bool power: false
    property bool controlCenter: false

    function toggle(name: string): void {
        if (name === "wallpapers")
            root.wallpapers = !root.wallpapers;
        else if (name === "launcher")
            root.launcher = !root.launcher;
        else if (name === "bluetooth")
            root.bluetooth = !root.bluetooth;
        else if (name === "power")
            root.power = !root.power;
        else if (name === "controlcenter")
            root.controlCenter = !root.controlCenter;
    }
}
