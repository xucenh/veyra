//@ pragma UseQApplication

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

import qs.services
import qs.components.Bar
import qs.components.Popups
import qs.components.Wallpaper
import qs.components.Notifications
import qs.components.Screenshot
import qs.components.Lock
import qs.components.Settings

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

    // Single qsnative daemon process: color watch + nightlight + clipboard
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

    // Appearance settings: instantiate at boot so `qs ipc call settings get`
    // restores bar/font/icon scales before the first frame, and the watch
    // push (`settings update`) always lands.
    readonly property var settingsService: Settings

    // Display manager: instantiate at boot so stored rows auto-apply through
    // the session backend before the first panel open.
    readonly property var displaysService: Displays

    // MIME defaults: instantiate at boot so the full type index (python3,
    // one fork) is ready before the settings tab opens.
    readonly property var mimeAppsService: MimeApps

    SettingsWindow {}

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

    // niri-only: one click-catcher per screen, so a click on any OTHER monitor
    // dismisses the open panel. Mapped once at boot (never unmapped/resized —
    // see the file), fully click-through unless a foreign panel is open.
    Variants {
        id: dismissCatchers
        // niri-only surface: an empty model means the object (and its layer
        // surface) never exists at all on Hyprland.
        model: Session.isNiri ? Quickshell.screens : []
        DismissCatcher {}
    }

    // Swap/move dispatches on some compositors (Hyprland) emit no event, so
    // `hyprland.lua` calls this right after them. Refreshing windows re-reads
    // every layout position, and Taskbar's listeners re-sort from there.
    // Routed through the session backend: a niri session never exposes this
    // IPC and never needs it (niri emits layout events itself).
    IpcHandler {
        target: "taskbar"
        // Hyprland-only endpoint: never registered on niri.
        enabled: !Session.isNiri
        function layoutsync(): void {
            if (Session.ops)
                Session.ops.refreshWindows();
        }
    }

    IpcHandler {
        target: "panel"
        function toggle(name: string): void {
            Panels.toggle(name);
        }
    }

    // Drives the focused monitor's shared popup host: one surface per bar,
    // content swaps inside it (see PopupHost). Only the focused bar is
    // affected; other bars keep whatever they show.
    Connections {
        target: Panels
        function onCurrentChanged() {
            const target = root.focusedBar();
            if (!target)
                return;
            if (Panels.current === "")
                root.closeHosts();
            else if (!(target.hostOpen && target.hostPanel === Panels.current))
                target.openHostPanel(Panels.current, Panels.openX);
        }

        // Dismissal from another output's DismissCatcher (niri). Goes through
        // every bar because the open host is not necessarily the focused
        // bar's anymore — clicking the other monitor moves output focus, and
        // routing the close to only the focused bar would close nothing.
        function onCloseRequested() {
            root.closeHosts();
        }
    }

    function closeHosts() {
        for (const b of bars.instances) {
            if (b.hostOpen)
                b.closeHost();
        }
    }

    function focusedBar() {
        const name = Session.focusedOutputName;
        for (const b of bars.instances) {
            if (b.screen && b.screen.name === name)
                return b;
        }
        return bars.instances[0] || null;
    }
}
