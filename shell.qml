//@ pragma UseQApplication

// Telegram's Qt tray icon sometimes re-registers its StatusNotifierItem from a
// bus connection that is already gone, so Quickshell's SNI watcher warns
// "Ignoring invalid StatusNotifierItem registration" once per boot. Upstream
// and harmless (the live item registers fine right after).
//
// The rule CANNOT live here: `//@ pragma Env` is applied inside launch(), but
// Quickshell reads QT_LOGGING_RULES earlier (LogManager::init, right after CLI
// parsing), so a pragma for logging rules is dead code — this file used to
// carry one and the warning kept appearing. The launch command owns it: start
// the shell with `veyra`, which execs quickshell with
//   --log-rules quickshell.service.sni.watcher.warning=false
// Remove it when debugging the tray: the rest of that category is real startup
// DBus failures.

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

    readonly property string veyra: Quickshell.shellDir + "/veyra/target/release/veyra"

    // matugen.colors: the daemon is the ONLY watcher (colors.rs) and pushes the
    // palette over the control socket; the shell's FileView reads it once for
    // the first frame, before the daemon exists.

    // Single veyra daemon process: control socket (settings + store + the
    // matugen.colors watch) + nightlight + clipboard history + kblayout run as
    // threads in one detached binary
    // (survives shell reloads). One-shot `ensure-daemon <pid>` pings all
    // sockets and spawns only when something is dead — never `running: true` (a
    // child daemon would die with every reload, the old alternating
    // empty-state bug).
    //
    // The pid binds the pair ONE WAY ONLY: the daemon watches /proc/<pid> and
    // exits as soon as this shell dies. The shell does not monitor the daemon
    // (no revive loop) — if veyra dies, its sockets just stop answering and
    // the QML clients retry. The sockets live in a per-pid runtime dir, so a
    // second quickshell process (another project) gets its own daemon and its
    // own sockets instead of fighting over the global ones.
    // The daemon is pure prep work (settings writes, clipboard history, gamma),
    // so it starts after the first frames: its exec + wayland connect + socket
    // setup used to compete with the bar's own QML build on battery. The three
    // socket clients (Settings/Clipboard/NightLight) retry every 1.5 s, so
    // nothing is lost — they just connect on their first retry instead of at
    // t=0 (until then Settings persists through the one-shot CLI fallback).
    Process {
        id: veyraDaemon
        command: [veyra, "ensure-daemon", "" + Quickshell.processId]
        running: Startup.warm
        // ensure-daemon waits until every socket answers, so this is the
        // moment the socket clients may dial. Never reset it: a later daemon
        // death is handled by the clients' own retry timers.
        onExited: Startup.daemonReady = true
    }

    // Keep the singletons (and their socket clients) instantiated from startup.
    readonly property var nightLightService: NightLight

    // Native clipboard history. The daemon binds ext_data_control itself (no
    // wl-clipboard/cliphist) and owns the SQLite history; Clipboard.qml
    // mirrors it over a Unix socket. Spawned via `veyraDaemon` above.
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

    // Appearance settings: instantiate at boot so settings.json is restored
    // (FileView) before the first frame and the control socket is connected
    // early (veyra daemon starts at Startup.warm).
    readonly property var settingsService: Settings

    // Power mode: instantiate at boot so the profile is adopted (and its
    // shadow/animation rule applied) before the first bar frame.
    readonly property var powerModeService: PowerMode

    // niri look toggles: instantiate at boot so its `Startup.warm` push
    // reconciles every ~/.config/niri/<folder>/active.kdl with settings.json
    // even if the settings window is never opened.
    readonly property var niriLookService: NiriLook

    // kitty terminal opacity: the shell transparency written into kitty's
    // config. Instantiated at boot for its `Startup.warm` push; veyra also
    // signals running kitty to reload, since includes are not watched.
    readonly property var kittyLookService: KittyLook

    // Hyprland twin: the same Settings knobs, pushed with one `hyprctl eval`
    // because Hyprland keeps runtime config in memory only and re-reads
    // hyprland.lua at boot. Instantiated at boot for its `Startup.warm` push;
    // inert (no fork, no timer) when the session is niri.
    readonly property var hyprLookService: HyprLook

    // Launcher service: instantiate at boot so its `Startup.warm`
    // `desktop.state` call runs even if the panel is never opened — the taskbar
    // tooltip's "open in terminal" action reads Launcher.terminal. The index,
    // the ranking and the usage cache live in veyra's desktop module.
    readonly property var launcherService: Launcher

    // Startup staging: keep the singleton (and its phase timers) alive from the
    // first tick. Heavy boot-time work hangs off `Startup.warm`/`settled`
    // instead of running while the first frames are still being built.
    readonly property var startupService: Startup

    // Display manager: instantiate at boot so stored rows auto-apply through
    // the session backend before the first panel open.
    readonly property var displaysService: Displays

    // Agent panel state: the session list singleton outlives the panel's lazy
    // Loader, so switching panels does not lose the last used cwd. Instantiated
    // from startup like the other long-lived services.
    readonly property var agentsService: Agents

    // MIME defaults are NOT indexed here: veyra builds the type index (and
    // ranks it) on the settings window's first `mime.query`, and drops it again
    // on `mime.release` when that window hides. Startup pays nothing, and the
    // snapshot never outlives the panel (see services/MimeApps.qml).

    // Settings window: created when `Settings.visible` flips true and DESTROYED
    // (not just hidden) when it flips false. A destroyed window destroys its
    // wl_surface, so every open gets a fresh surface with an empty output list —
    // Qt 6.12 keeps stale QPlatformScreen pointers in that list after a monitor
    // hotplug and crashes on the next screen-change event (see AGENTS.md);
    // reusing one long-lived toplevel accumulates that state, recreating it
    // does not. `active` load/destroy is synchronous; the window itself still
    // hides itself first via `visible: Settings.visible`.
    LazyLoader {
        active: Settings.visible
        SettingsWindow {}
    }

    // Pre-warm screencopy so the lock screen's first frame capture succeeds
    // (backend init fails if the first capture happens while locked).
    // Deliberately AFTER `Startup.settled`: creating this pulls a full output
    // frame through the GPU and was one of the most expensive boot steps on
    // battery. The lock screen is idle-locked after 10 minutes, so a 3 s
    // warm-up is long before the first real capture; locking within the first
    // three seconds is the only (accepted) edge case.
    LazyLoader {
        active: Startup.settled
        ScreencopyView {
            visible: false
            captureSource: Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
            live: false
        }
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
        id: bars
        model: Quickshell.screens
        Bar {}
    }

    // niri/dwl: one click-catcher per screen, so a click on any OTHER monitor
    // dismisses the open panel. Mapped the first time it has something to
    // catch, never unmapped afterwards (see the file); fully click-through
    // unless a foreign panel is open.
    Variants {
        id: dismissCatchers
        // Layer-catcher compositors only: an empty model means the object (and
        // its layer surface) never exists at all on Hyprland.
        model: Session.layerShellDismissal ? Quickshell.screens : []
        DismissCatcher {}
    }

    // Region-select overlay LAST on purpose. It shares the Overlay layer with
    // every popup (PopupBase/DismissCatcher are Overlay too), and niri (like
    // wlroots) stacks surfaces of the SAME layer in map order — the newest
    // surface is on top. Declared before the bars it mapped under the open
    // panel, so the freeze image was drawn below it: the panel stayed visible
    // on top of the "frozen" screen and swallowed the drag until it was
    // dismissed. Mapping last puts the overlay above every surface mapped
    // before it (bar popups, OSD, taskbar tip, dismiss catchers) while they
    // stay OPEN underneath — they are just frozen into the picture. Every
    // overlay arms lazily now, so a surface CAN map after this one; map order
    // no longer matters because `PopupBase.frozenOut`, `ToastHost` and
    // `DismissCatcher.capturing` all shut themselves off while
    // `Screenshot.regionActive` (see AGENTS.md). That is also why this overlay
    // is armed on first use: boot maps only the bar + wallpaper.
    // Transient xdg popups (tray menus) are ungrabbed by the keyboard-focus
    // change anyway.
    // Do not move this back above the bars, and do not "fix" it by closing
    // panels on screenshot.
    Variants {
        id: regionSelects
        model: Quickshell.screens
        RegionSelect {}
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

        // Dismissal from another output's DismissCatcher (niri/dwl). Goes
        // through every bar because the open host is not necessarily the
        // focused bar's anymore — clicking the other monitor moves output
        // focus, and routing the close to only the focused bar would close
        // nothing.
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
