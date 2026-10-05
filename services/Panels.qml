pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root

    property bool wallpapers: false
    property bool launcher: false
    property bool bluetooth: false
    property bool network: false
    property bool tray: false
    property bool calendar: false
    property bool notifications: false
    property bool power: false
    property bool controlCenter: false
    property bool nightLight: false
    property bool clipboard: false
    property bool media: false

    function toggle(name: string): void {
        if (name === "wallpapers")
            root.wallpapers = !root.wallpapers;
        else if (name === "launcher")
            root.launcher = !root.launcher;
        else if (name === "bluetooth")
            root.bluetooth = !root.bluetooth;
        else if (name === "network")
            root.network = !root.network;
        else if (name === "tray")
            root.tray = !root.tray;
        else if (name === "calendar")
            root.calendar = !root.calendar;
        else if (name === "notifications")
            root.notifications = !root.notifications;
        else if (name === "power")
            root.power = !root.power;
        else if (name === "controlcenter")
            root.controlCenter = !root.controlCenter;
        else if (name === "nightlight")
            root.nightLight = !root.nightLight;
        else if (name === "clipboard")
            root.clipboard = !root.clipboard;
        else if (name === "media")
            root.media = !root.media;
    }
}
