pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Global appearance settings. Source of truth is
// ~/.config/quickshell/settings.json, owned by qsnative
// (`qsnative settings get/set` + settings-watch thread pushing
// `qs ipc call settings update`). This singleton is the UI-facing
// state: bar height, global font/icon multipliers, font families,
// animation + shadow switches, and the settings window visibility.
Singleton {
    id: root

    readonly property string qsnative: Quickshell.shellDir + "/qsnative/target/release/qsnative"

    // Ranges (also enforced in the window sliders).
    readonly property int barMin: 24
    readonly property int barMax: 48
    readonly property int barDefault: 36
    // Top gap (px) between the screen edge and a FLOATING pill. Applied INSIDE
    // the bar surface (see BarPopup), never as a layer-shell margin — a
    // margin change on an already-mapped surface is not reliably re-applied at
    // startup, which left the bar inset-but-sharp after a restart.
    readonly property int barTopGap: 3
    readonly property int barMarginMin: 0
    readonly property int barMarginMax: 400
    readonly property int barMarginDefault: 100
    readonly property real scaleMin: 0.8
    readonly property real scaleMax: 1.5

    property int barHeight: root.barDefault
    // Floating island (inset pill) vs sticky (full-width bar stuck to the top
    // edge). Only the PILL geometry changes: the bar's layer surface is always
    // full-width and pinned to the top edge, so toggling this never resizes or
    // re-margins the surface.
    property bool barFloating: true
    // Side inset (px) applied left/right when the bar floats. Sticky ignores it.
    property int barSideMargin: root.barMarginDefault
    property real fontScale: 1.0
    property real iconScale: 1.0
    property string fontRegular: "Iosevka"
    property string fontFixed: "Iosevka Fixed"
    property string fontIcons: "IosevkaTerm Nerd Font"
    // Master kill-switch for every shell animation/transition/fade
    // (Behavior.enabled gates + transition/animation durations). Off = every
    // state change applies instantly. Compositor (Hyprland) animations are
    // NOT touched by this.
    property bool animationsEnabled: true
    // Kill-switch for every drop shadow (bar + all popups). Off = flat
    // surfaces, no RectangularShadow rendered.
    property bool shadowsEnabled: true

    // Settings app window visibility (normal OS window, NOT Panels/host).
    property bool visible: false

    // Emitted right BEFORE `visible` flips false. The window uses it to park
    // keyboard focus on a plain item while it is still mapped — Wayland's
    // text-input-v3 plugin only releases its "focused surface" on a
    // focus-object change made while that surface is alive (see SettingsWindow).
    // shell.qml DESTROYS the window right after this (fresh wl_surface per open,
    // see the Qt 6.12 crash note in AGENTS.md).
    signal hiding()

    function show(): void {
        root.visible = true;
    }
    function hide(): void {
        if (!root.visible)
            return;
        root.hiding();
        root.visible = false;
    }
    // Rapid super+comma presses (key repeat, double tap) fire one
    // `qs ipc call settings toggle` per repeat, and mapping then unmapping the
    // settings window inside the same frames is exactly the Qt 6.12 Wayland
    // crash window (see AGENTS.md). A toggle that arrives before the previous
    // open/close has settled is DROPPED and restarts the timer, so a whole key
    // repeat burst collapses into the single action of its first press (hold =
    // open; release, wait, press again = close) and the surface can never be
    // mapped/unmapped in the same frames. The timer starts after the action, so
    // the first open's window creation time does not eat into the cooldown.
    property bool _settling: false

    // Timestamp of the last local (UI-driven) settings change; see
    // schedulePersist(). Covers the 300 ms write debounce plus the watcher's
    // 1 s poll and the forked `qs ipc` push latency.
    property double localChangeAt: 0
    readonly property int pushGuardMs: 2500

    function toggle(): void {
        if (root._settling) {
            settleTimer.restart();
            return;
        }
        if (root.visible)
            root.hide();
        else
            root.show();
        root._settling = true;
        settleTimer.restart();
    }

    function clampInt(v, lo, hi) {
        return Math.max(lo, Math.min(hi, Math.round(v)));
    }
    function clampReal(v, lo, hi) {
        return Math.max(lo, Math.min(hi, v));
    }

    function setBarHeight(h) {
        const c = root.clampInt(h, root.barMin, root.barMax);
        if (c === root.barHeight)
            return;
        root.barHeight = c;
        root.schedulePersist();
    }
    function setFontScale(s) {
        const c = root.clampReal(s, root.scaleMin, root.scaleMax);
        if (Math.abs(c - root.fontScale) < 0.0005)
            return;
        root.fontScale = c;
        root.schedulePersist();
    }
    function setIconScale(s) {
        const c = root.clampReal(s, root.scaleMin, root.scaleMax);
        if (Math.abs(c - root.iconScale) < 0.0005)
            return;
        root.iconScale = c;
        root.schedulePersist();
    }
    function setFontRegular(name) {
        const t = (name || "").trim();
        if (t === "" || t === root.fontRegular)
            return;
        root.fontRegular = t;
        root.schedulePersist();
    }
    function setFontFixed(name) {
        const t = (name || "").trim();
        if (t === "" || t === root.fontFixed)
            return;
        root.fontFixed = t;
        root.schedulePersist();
    }
    function setFontIcons(name) {
        const t = (name || "").trim();
        if (t === "" || t === root.fontIcons)
            return;
        root.fontIcons = t;
        root.schedulePersist();
    }
    function setAnimationsEnabled(v) {
        const b = !!v;
        if (b === root.animationsEnabled)
            return;
        root.animationsEnabled = b;
        root.schedulePersist();
    }
    function setShadowsEnabled(v) {
        const b = !!v;
        if (b === root.shadowsEnabled)
            return;
        root.shadowsEnabled = b;
        root.schedulePersist();
    }
    function setBarFloating(v) {
        const b = !!v;
        if (b === root.barFloating)
            return;
        root.barFloating = b;
        root.schedulePersist();
    }
    function setBarSideMargin(m) {
        const c = root.clampInt(m, root.barMarginMin, root.barMarginMax);
        if (c === root.barSideMargin)
            return;
        root.barSideMargin = c;
        root.schedulePersist();
    }

    function resetDefaults(): void {
        root.barHeight = root.barDefault;
        root.barSideMargin = root.barMarginDefault;
        root.fontScale = 1.0;
        root.iconScale = 1.0;
        root.fontRegular = "Iosevka";
        root.fontFixed = "Iosevka Fixed";
        root.fontIcons = "IosevkaTerm Nerd Font";
        root.animationsEnabled = true;
        root.shadowsEnabled = true;
        root.barFloating = true;
        root.schedulePersist();
    }

    function toJson(): string {
        return JSON.stringify({
            barHeight: root.barHeight,
            barSideMargin: root.barSideMargin,
            fontScale: root.fontScale,
            iconScale: root.iconScale,
            fontRegular: root.fontRegular,
            fontFixed: root.fontFixed,
            fontIcons: root.fontIcons,
            animationsEnabled: root.animationsEnabled,
            shadowsEnabled: root.shadowsEnabled,
            barFloating: root.barFloating
        });
    }

    // Startup + watch path: assigns without persisting (no write loop).
    function applyJson(json) {
        let data;
        try {
            data = JSON.parse(json);
        } catch (e) {
            console.warn("Settings: bad JSON: " + e);
            return;
        }
        if (data === null || typeof data !== "object")
            return;
        if (typeof data.barHeight === "number")
            root.barHeight = root.clampInt(data.barHeight, root.barMin, root.barMax);
        if (typeof data.barSideMargin === "number")
            root.barSideMargin = root.clampInt(data.barSideMargin, root.barMarginMin, root.barMarginMax);
        if (typeof data.fontScale === "number")
            root.fontScale = root.clampReal(data.fontScale, root.scaleMin, root.scaleMax);
        if (typeof data.iconScale === "number")
            root.iconScale = root.clampReal(data.iconScale, root.scaleMin, root.scaleMax);
        if (typeof data.fontRegular === "string" && data.fontRegular.trim() !== "")
            root.fontRegular = data.fontRegular.trim();
        if (typeof data.fontFixed === "string" && data.fontFixed.trim() !== "")
            root.fontFixed = data.fontFixed.trim();
        if (typeof data.fontIcons === "string" && data.fontIcons.trim() !== "")
            root.fontIcons = data.fontIcons.trim();
        if (typeof data.animationsEnabled === "boolean")
            root.animationsEnabled = data.animationsEnabled;
        if (typeof data.shadowsEnabled === "boolean")
            root.shadowsEnabled = data.shadowsEnabled;
        if (typeof data.barFloating === "boolean")
            root.barFloating = data.barFloating;
    }

    function schedulePersist() {
        // Remember WHEN the last local change happened: qsnative's settings
        // watcher polls the file once a second and delivers its snapshot
        // through `qs ipc` (a forked process), so a push can carry values from
        // BEFORE this change and land right after it. Applying that reverted
        // the checkbox the user had just clicked (it flipped and flipped back,
        // retries eventually winning). Pushes inside this window are ignored;
        // genuinely external edits still arrive through the FileView watch,
        // which always reads the CURRENT file.
        root.localChangeAt = Date.now();
        persistTimer.restart();
    }

    Timer {
        id: settleTimer
        interval: 400
        repeat: false
        onTriggered: root._settling = false
    }

    Timer {
        id: persistTimer
        interval: 300
        repeat: false
        onTriggered: {
            // A write in flight must not swallow this one: assigning `command`
            // to a running Process and re-setting `running` is a no-op, so the
            // newest state would never reach the file and the FileView watch
            // would apply the older snapshot (checkbox flipping back). Retry
            // instead — the qsnative write takes milliseconds.
            if (writer.running) {
                persistTimer.restart();
                return;
            }
            writer.command = [root.qsnative, "settings", "set", root.toJson()];
            writer.running = true;
        }
    }

    Process {
        id: writer
        command: ["true"]
        running: false
    }

    // Restore in-process (FileView, no qsnative fork): settings are needed for
    // the very first bar frame, so this must not wait on a process spawn.
    // In-process writes still go through qsnative (`settings set`), and its
    // watch thread pushes later changes back over IPC.
    FileView {
        id: settingsFile
        path: (Quickshell.env("HOME") || "") + "/.config/quickshell/settings.json"
        onLoaded: {
            const t = this.text().trim();
            if (t !== "")
                root.applyJson(t);
        }
    }

    IpcHandler {
        target: "settings"
        function show(): void {
            root.show();
        }
        function hide(): void {
            root.hide();
        }
        function toggle(): void {
            root.toggle();
        }
        function update(json: string): void {
            if (Date.now() - root.localChangeAt < root.pushGuardMs)
                return;
            root.applyJson(json);
        }
    }
}
