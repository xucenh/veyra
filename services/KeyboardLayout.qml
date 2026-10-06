pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Live keyboard layout: polls `hyprctl devices -j`, refreshes on every
// Hyprland `activelayout` event. English -> "en", Persian -> "pr".
Singleton {
    id: root

    property string layout: "en"
    property string keyboardDevice: ""

    Process {
        id: kbProc
        command: ["hyprctl", "devices", "-j"]
        stdout: StdioCollector {
            onStreamFinished: root.applyLayout(this.text)
        }
    }

    Process {
        id: switchProc
        command: ["hyprctl", "switchxkblayout", root.keyboardDevice, "next"]
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "activelayout" && !kbProc.running)
                kbProc.running = true;
        }
    }

    Component.onCompleted: root.refresh()

    function refresh(): void {
        if (!kbProc.running)
            kbProc.running = true;
    }

    function cycle(): void {
        if (root.keyboardDevice !== "" && !switchProc.running)
            switchProc.running = true;
    }

    function applyLayout(json: string): void {
        try {
            const devs = JSON.parse(json).keyboards || [];
            let kb = null;
            for (const k of devs) {
                if (k.main) {
                    kb = k;
                    break;
                }
            }
            if (!kb && devs.length > 0)
                kb = devs[0];
            if (!kb)
                return;
            if (kb.name)
                root.keyboardDevice = kb.name;
            const name = String(kb.active_keymap || kb.layout || "en").toLowerCase();
            if (name.indexOf("persian") >= 0 || name.indexOf("farsi") >= 0 || name.indexOf("iran") >= 0 || name.indexOf("ir") === 0)
                root.layout = "pr";
            else if (name.indexOf("english") >= 0 || name.indexOf("us") === 0)
                root.layout = "en";
            else
                root.layout = name.substring(0, 2);
        } catch (e) {
        }
    }
}
