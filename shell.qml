//@ pragma UseQApplication

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

import qs.services
import qs.components.Bar
import qs.components.Popups
import qs.components.Wallpaper
import qs.components.Notifications
import qs.components.Screenshot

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

    // Native blue-light filter daemon. It binds Hyprland's CTM protocol and
    // stays alive for as long as the shell runs; NightLight talks to it over a
    // Unix socket. The daemon's single-instance guard survives shell reloads.
    Process {
        id: nightLightDaemon
        command: [qsnative, "nightlight", "daemon"]
        running: true
    }

    // Keep the singleton (and its socket client) instantiated from startup.
    readonly property var nightLightService: NightLight

    Variants {
        model: Quickshell.screens
        WallpaperBackground {}
    }

    // Notification daemon lives as long as the shell; keep a hard reference so
    // the singleton is instantiated even before the bar requests it.
    readonly property var notificationService: Notifications

    ToastHost {
        id: toastHost
    }

    // Region-select overlays for `qs ipc call screenshot area`. Hard reference
    // so the singleton (and its IPC handler) is alive before the first call.
    readonly property var screenshotService: Screenshot

    // OSD service: keep the singleton alive at startup so its Pipewire tracker
    // and backlight watcher bind before the first volume/brightness change.
    readonly property var osdService: Osd

    Variants {
        id: regionSelects
        model: Quickshell.screens
        RegionSelect {}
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

    // Drives the bars of the focused monitor for the IPC-toggled panels.
    Connections {
        target: Panels
        function onWallpapersChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleWallpaperPanel();
        }
        function onLauncherChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleLauncherPanel();
        }
        function onBluetoothChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleBluetoothPanel();
        }
        function onPowerChanged() {
            const target = root.focusedBar();
            if (target)
                target.togglePowerPanel();
        }
        function onControlCenterChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleControlCenterPanel();
        }
        function onNightLightChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleNightLightPanel();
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
