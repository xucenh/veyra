//@ pragma UseQApplication

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

import qs.services
import qs.components.Bar
import qs.components.Popups
import qs.components.Wallpaper

ShellRoot {
    id: root

    readonly property string qsnative: Quickshell.shellDir + "/qsnative/target/release/qsnative"

    Process {
        id: readProcess
        command: [qsnative, "read"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: Colors.applyJson(this.text)
        }
    }

    Process {
        id: watchDaemon
        command: [qsnative, "watch"]
        running: true
    }

    Variants {
        model: Quickshell.screens
        WallpaperBackground {}
    }

    Variants {
        id: bars
        model: Quickshell.screens
        Bar {}
    }

    IpcHandler {
        target: "panel"
        function toggle(name: string): void {
            Panels.toggle(name);
        }
    }

    // Drives the wallpaper picker of the currently focused bar/panel.
    Connections {
        target: Panels
        function onWallpapersChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleWallpaperPanel();
        }
    }

    function focusedBar() {
        const name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "";
        for (const b of bars.instances) {
            if (b.screen && b.screen.name === name)
                return b;
        }
        return bars.instances[0] || null;
    }
}
