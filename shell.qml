//@ pragma UseQApplication

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland

import qs.services
import qs.components.Bar
import qs.components.Popups
import qs.components.Wallpaper
import qs.components.Notifications
import qs.components.Screenshot
import qs.components.Lock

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

    // Single qsnative daemon process: color watch + nightlight CTM + clipboard
    // history run as three threads in one detached binary (survives shell
    // reloads). One-shot `ensure-daemon` pings all sockets and spawns only
    // when something is dead — never `running: true` (a child daemon would
    // die with every reload, the old alternating empty-state bug).
    Process {
        id: qsnativeDaemon
        command: [qsnative, "ensure-daemon"]
        running: true
    }

    // Keep the singletons (and their socket clients) instantiated from startup.
    readonly property var nightLightService: NightLight

    // Native clipboard history. The daemon binds ext_data_control itself (no
    // wl-clipboard/cliphist) and owns the SQLite history; Clipboard.qml
    // mirrors it over a Unix socket. Spawned via `qsnativeDaemon` above.
    readonly property var clipboardService: Clipboard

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

    // PolicyKit agent: instantiate at boot so the agent registers on the
    // session bus before any app asks for authorization. Daemon-driven — the
    // popup shows on the focused bar whenever a request arrives.
    readonly property var polkitService: Polkit

    // Session lock: instantiate at boot so `qs ipc call lock lock` always
    // works. The ONE long-lived WlSessionLock — a second concurrent lock is
    // ignored by design, and a crash bricks to solid color (secure by default).
    readonly property var lockService: Lock

    // Pre-warm screencopy so the lock screen's first frame capture succeeds
    // (backend init fails if the first capture happens while locked).
    ScreencopyView {
        visible: false
        captureSource: Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
        live: false
    }

    WlSessionLock {
        id: sessionLock
        locked: Lock.locked
        LockSurface {}
    }

    Connections {
        target: Polkit
        function onActiveChanged() {
            const target = root.focusedBar();
            if (!target)
                return;
            if (Polkit.active)
                target.showPolkit();
            else
                target.hidePolkit();
        }
    }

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
        function onNetworkChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleNetworkPanel();
        }
        function onTrayChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleTrayPanel();
        }
        function onCalendarChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleCalendarPanel();
        }
        function onNotificationsChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleNotificationPanel();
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
        function onClipboardChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleClipboardPanel();
        }
        function onMediaChanged() {
            const target = root.focusedBar();
            if (target)
                target.toggleMediaPanel();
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
