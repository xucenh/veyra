pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Global appearance settings. Source of truth is
// ~/.config/quickshell/settings.json, owned by qsnative. Writes go over the
// daemon's control socket (`settings.set`, one write — no fork); the daemon
// pushes EXTERNAL edits back on the same connection, and the FileView below
// covers the first frame and a dead daemon. This singleton is the UI-facing
// state: bar height, global font/icon multipliers, font families,
// animation + shadow switches, and the settings window visibility.
Singleton {
    id: root

    readonly property string qsnative: Quickshell.shellDir + "/qsnative/target/release/qsnative"

    // Ranges (also enforced in the window sliders).
    readonly property int barMin: 24
    readonly property int barMax: 48
    readonly property int barDefault: 36
    // Top gap (px) between the screen edge and a FLOATING pill (also the
    // island's top inset). Applied INSIDE the bar surface (see BarPopup), never
    // as a layer-shell margin — a margin change on an already-mapped surface is
    // not reliably re-applied at startup, which left the bar inset-but-sharp
    // after a restart. Only meaningful while floating or in island mode; a
    // sticky bar stays flush to the edge.
    readonly property int barTopGapDefault: 3
    readonly property int barTopGapMin: 0
    readonly property int barTopGapMax: 60
    property int barTopGap: root.barTopGapDefault
    readonly property int barMarginMin: 0
    readonly property int barMarginMax: 400
    readonly property int barMarginDefault: 100
    readonly property real scaleMin: 0.8
    readonly property real scaleMax: 1.5
    // Shape: ONE knob drives every corner in the shell (see services/Radii.qml)
    // — bar pill, panels, rows, buttons, chips, tracks. 1.0 = the designed
    // shape (pills fully round, panels 32 px), 0 = sharp everywhere. Borders are
    // per surface because a border only makes sense on a big container.
    readonly property real roundnessMin: 0.0
    readonly property real roundnessMax: 1.0
    readonly property int borderMin: 0
    readonly property int borderMax: 6

    property int barHeight: root.barDefault
    // Floating island (inset pill) vs sticky (full-width bar stuck to the top
    // edge). Only the PILL geometry changes: the bar's layer surface is always
    // full-width and pinned to the top edge, so toggling this never resizes or
    // re-margins the surface.
    property bool barFloating: true
    // Dynamic island mode: the pill shrinks to a small centered pill and every
    // bar widget is dropped (BarZone renders an empty model, so the Loaders
    // destroy their QML objects). Nothing lives inside it yet — this is only
    // the geometry + emptiness half of the feature.
    property bool dynamicIslandMode: false
    // ── dynamic island geometry ──────────────────────────────────────────
    // ONE source for the resting island rect. The bar pill (BarPopup) draws at
    // this size and the island surface (components/Island/IslandSurface.qml)
    // seeds FROM this exact rect, so the two can never drift apart and the
    // launcher visibly grows out of the pill. The island always floats: it
    // keeps the floating top gap even when the bar itself is sticky.
    readonly property real islandMaxWidth: 220
    readonly property real islandMinSideInset: 12
    readonly property real islandTopInset: root.barTopGap
    // Pill width for a surface of `screenWidth` (the bar's panel width is the
    // screen width). Clamped by islandMaxWidth and by the min side inset, so
    // the island never touches a screen edge.
    function islandWidth(screenWidth) {
        return Math.min(root.islandMaxWidth,
            Math.max(0, screenWidth - 2 * root.islandMinSideInset));
    }
    // Side inset (px) applied left/right in BOTH states; only the top gap is
    // floating-only (sticky stays flush to the top edge and square).
    property int barSideMargin: root.barMarginDefault
    // ── bar layout ───────────────────────────────────────────────────────
    // Ordered widget ids per zone, plus everything registered in
    // services/BarWidgets.qml that is NOT listed here = disabled (never
    // instantiated). The right zone is listed LEFT-to-RIGHT visually, so the
    // default list starts at the tray and ends at the clock.
    property var barLeft: ["workspaces", "media"]
    property var barCenter: ["taskbar"]
    property var barRight: ["tray", "keyboard", "notifications", "bluetooth",
        "network", "battery", "clock"]
    property real fontScale: 1.0
    property real iconScale: 1.0
    property string fontRegular: "Iosevka"
    property string fontFixed: "Iosevka Fixed"
    property string fontIcons: "IosevkaTerm Nerd Font"
    // Master kill-switch for EVERY animation on the desktop: every shell
    // Behavior/fade/spinner AND niri's own animations (NiriLook maps the
    // `animations` folder onto this flag). Off = instant state changes
    // everywhere, no niri-only twin switch.
    property bool animationsEnabled: true
    // Kill-switch for EVERY drop shadow in the desktop: the bar pill, every
    // popup (RectangularShadow) and the compositor's window shadow (NiriLook /
    // HyprLook). One switch, no compositor-only twin.
    property bool shadowsEnabled: true
    // ── shadow tuning ────────────────────────────────────────────────────
    // ONE set of sliders for the whole desktop. Options the targets share are
    // ONE stored value, exactly like the blur tuning above:
    //   softness  niri layout.shadow.softness  Hyprland decoration.shadow.range
    //             shell RectangularShadow.blur
    //   spread    niri layout.shadow.spread     shell RectangularShadow.spread
    //             (Hyprland has `scale`, which is a different unit; below)
    //   offset    niri layout.shadow.offset     Hyprland decoration.shadow.offset
    //             shell RectangularShadow.offset
    // Hyprland-only: shadow falloff (render power), scale and sharp.
    // niri-only: draw-behind-window.
    // The 24/8/8 maxima keep blur + spread + offset inside the 40px shadow
    // frame the bar pill and every panel already reserve.
    property int shadowSoftness: 14
    property int shadowSpread: 2
    property int shadowOffsetX: 0
    property int shadowOffsetY: 0
    property int hyprShadowRenderPower: 3
    property real hyprShadowScale: 1.0
    property bool hyprShadowSharp: false
    property bool niriShadowBehindWindow: true
    readonly property int shadowSoftnessMin: 0
    readonly property int shadowSoftnessMax: 24
    readonly property int shadowSpreadMin: 0
    readonly property int shadowSpreadMax: 8
    readonly property int shadowOffsetMin: -8
    readonly property int shadowOffsetMax: 8
    readonly property int hyprShadowRenderPowerMin: 1
    readonly property int hyprShadowRenderPowerMax: 4
    readonly property real hyprShadowScaleMin: 0.05
    readonly property real hyprShadowScaleMax: 2.0
    // ONE rounding control for the whole desktop: `cornersEnabled` is the
    // on/off switch (sharp vs round everywhere) and `roundness` how round.
    // Radii.* in the shell and niri's geometry-corner-radius both read
    // `effectiveRoundness` — never `roundness` directly. There is no
    // niri-only corner toggle.
    property bool cornersEnabled: true
    property real roundness: 1.0
    readonly property real effectiveRoundness:
        root.cornersEnabled ? root.roundness : 0
    // Window corner radius for the COMPOSITOR, not the shell: niri writes it as
    // `geometry-corner-radius` (NiriLook) and Hyprland as `decoration:rounding`
    // (HyprLook). 18 px at full roundness matches the bar pill at the default
    // 36 px height, so shell and windows share one shape. Derived here so the
    // two compositors can never drift apart.
    readonly property real windowCornerBase: 18
    readonly property int windowCorner:
        Math.round(root.windowCornerBase * root.effectiveRoundness)
    // ONE border setting for the whole desktop: bar pill, every panel AND niri's
    // window border read the same tuple (toggle + width + opacity). There is no
    // separate niri border knob on purpose — shell and compositor are one look.
    //   bordersEnabled = master switch (off => width 0 everywhere, slider inert)
    //   borderWidth    = stored thickness (survives a toggle-off)
    //   borderOpacity  = translucent accent vs solid
    property bool bordersEnabled: true
    property int borderWidth: 1
    // The bar pill gets its own thickness (it usually wants a fatter hairline
    // than the panels), everything else — every panel AND the niri window
    // border — uses borderWidth.
    property int barBorderWidth: 1
    // Effective widths — the ONLY thing components and niri may read.
    readonly property int border: root.bordersEnabled ? root.borderWidth : 0
    readonly property int barBorder: root.bordersEnabled ? root.barBorderWidth : 0
    // Borders drawn with opacity (40%) or solid. Drives BOTH sides: the shell's
    // hairline below and every niri border colour (services/NiriLook.qml).
    property bool borderOpacity: true
    // One hairline colour for every shell border (bar + panels): matugen's
    // PRIMARY, translucent unless Settings.borderOpacity is off.
    readonly property color borderColor: Qt.rgba(Colors.primary.r,
        Colors.primary.g, Colors.primary.b, root.borderOpacity ? 0.4 : 1.0)

    // ── transparency + blur ──────────────────────────────────────────────
    // ONE transparency switch for every shell surface: the bar pill and every
    // panel (shared popup host, OSD, taskbar tip, polkit, ...). `transparency`
    // is the level (0 = opaque, max = nearly transparent); components apply it
    // through `surface()` so a theme role keeps its own hue.
    property bool transparencyEnabled: true
    property real transparency: 0.25
    // Child of the transparency switch: also fade every NEUTRAL inner surface
    // (input fields, list rows, content panels, buttons, hover state layers)
    // to the same level. Accent fills (primary/secondary selection pills,
    // active tiles) stay solid: fading those reads as a washed-out colour,
    // not as a transparent surface. Off = inner surfaces keep their solid
    // palette colour.
    property bool transparencyInner: false
    readonly property real transparencyMin: 0.0
    readonly property real transparencyMax: 0.9
    readonly property real surfaceOpacity:
        root.transparencyEnabled ? 1.0 - root.transparency : 1.0
    // Alpha for inner surfaces: the parent level, or fully opaque when the
    // parent or the child option is off.
    readonly property real innerOpacity:
        (root.transparencyEnabled && root.transparencyInner) ? root.surfaceOpacity : 1.0

    // ONE blur switch for the whole desktop. services/NiriLook.qml and
    // services/HyprLook.qml map it onto the compositor's window blur, and the
    // bar/panels request ext-background-effect blur for their own surfaces.
    // `shellBlur` is the derived "visible" flag: an opaque surface has nothing
    // to show behind it, so no blur is requested (and no GPU spent).
    property bool blurEnabled: true
    // ── compositor blur tuning ───────────────────────────────────────────
    // ONE set of sliders for whichever compositor is running. Options that
    // exist on both sides are ONE stored value:
    //   passes          niri blur.passes      Hyprland decoration.blur.passes
    //   noise           niri blur.noise       Hyprland decoration.blur.noise
    //   saturation      niri blur.saturation  Hyprland decoration.blur.vibrancy
    // Hyprland's vibrancy only BOOSTS saturation, so the shared value is a
    // multiplier (1 = unchanged) and the Hyprland side uses the part above 1.
    // Options only one compositor has are separate and the settings window
    // hides them on the other session.
    property int blurPasses: 5
    property real blurNoise: 0.0
    property real blurSaturation: 1.0
    // niri-only: pixel offset multiplier for each blur pass.
    property real niriBlurOffset: 0.0
    // Hyprland-only: blur radius in px, plus its colour modulation.
    property int hyprBlurSize: 4
    property real hyprBlurContrast: 0.8916
    property real hyprBlurBrightness: 1.0
    readonly property int blurPassesMin: 1
    readonly property int blurPassesMax: 10
    readonly property real blurNoiseMin: 0.0
    readonly property real blurNoiseMax: 1.0
    readonly property real blurSaturationMin: 0.0
    readonly property real blurSaturationMax: 2.0
    readonly property real niriBlurOffsetMin: 0.0
    readonly property real niriBlurOffsetMax: 10.0
    readonly property int hyprBlurSizeMin: 0
    readonly property int hyprBlurSizeMax: 40
    readonly property real hyprBlurContrastMin: 0.0
    readonly property real hyprBlurContrastMax: 2.0
    readonly property real hyprBlurBrightnessMin: 0.0
    readonly property real hyprBlurBrightnessMax: 2.0
    readonly property real blurVibrancy:
        Math.max(0, Math.min(1, root.blurSaturation - 1))
    readonly property bool shellBlur: root.blurEnabled
        && root.surfaceOpacity < 0.999
    // Apply the transparency level to a shell surface colour (bar + panels
    // keep their theme roles, only the alpha changes).
    function surface(c: color): color {
        return Qt.rgba(c.r, c.g, c.b, c.a * root.surfaceOpacity);
    }
    // Same for an INNER surface (the child transparency option). Reads
    // `innerOpacity`, so every background that goes through here stays solid
    // until the option is enabled.
    function innerSurface(c: color): color {
        return Qt.rgba(c.r, c.g, c.b, c.a * root.innerOpacity);
    }

    // ── niri look toggles ────────────────────────────────────────────────
    // Quickshell OWNS these: each boolean rewrites
    // ~/.config/niri/<folder>/active.kdl through services/NiriLook.qml, and
    // niri's config watcher reloads by itself. Defaults mirror the variant
    // files, so a fresh settings.json reproduces the current desktop.
    property bool niriGaps: false

    // ── mullvad split tunneling ──────────────────────────────────────────
    // Desktop-entry ids the launcher starts through `mullvad-exclude`. Only
    // rules live here; the daemon owns the actual exclusion (per PID, volatile).
    property var mullvadBypass: []
    // Master switch for the PERSISTENT app rules only. The daemon's live
    // per-PID list is a different mechanism and is never affected: one-shot
    // ctrl+enter in the launcher, the taskbar toggle and the niri window
    // picker all bypass regardless of this flag.
    property bool mullvadBypassEnabled: true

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

    // Daemon control socket (qsnative/src/control.rs): saving costs one
    // write() instead of a process fork, and external file edits come back on
    // the same connection.
    readonly property string controlSock: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR") || "/tmp";
        return runtime + "/qsnative-" + Quickshell.processId + "/qsnative-control.sock";
    }
    // Exact text last handed to the daemon. The FileView watch fires on our own
    // write too; comparing content drops that echo without a time-based guard.
    property string lastSent: ""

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
    function setShadowSoftness(v) {
        const c = root.clampInt(v, root.shadowSoftnessMin, root.shadowSoftnessMax);
        if (c === root.shadowSoftness)
            return;
        root.shadowSoftness = c;
        root.schedulePersist();
    }
    function setShadowSpread(v) {
        const c = root.clampInt(v, root.shadowSpreadMin, root.shadowSpreadMax);
        if (c === root.shadowSpread)
            return;
        root.shadowSpread = c;
        root.schedulePersist();
    }
    function setShadowOffsetX(v) {
        const c = root.clampInt(v, root.shadowOffsetMin, root.shadowOffsetMax);
        if (c === root.shadowOffsetX)
            return;
        root.shadowOffsetX = c;
        root.schedulePersist();
    }
    function setShadowOffsetY(v) {
        const c = root.clampInt(v, root.shadowOffsetMin, root.shadowOffsetMax);
        if (c === root.shadowOffsetY)
            return;
        root.shadowOffsetY = c;
        root.schedulePersist();
    }
    function setHyprShadowRenderPower(v) {
        const c = root.clampInt(v, root.hyprShadowRenderPowerMin,
            root.hyprShadowRenderPowerMax);
        if (c === root.hyprShadowRenderPower)
            return;
        root.hyprShadowRenderPower = c;
        root.schedulePersist();
    }
    function setHyprShadowScale(v) {
        const c = root.clampReal(v, root.hyprShadowScaleMin, root.hyprShadowScaleMax);
        if (Math.abs(c - root.hyprShadowScale) < 0.005)
            return;
        root.hyprShadowScale = c;
        root.schedulePersist();
    }
    function setHyprShadowSharp(v) {
        const b = !!v;
        if (b === root.hyprShadowSharp)
            return;
        root.hyprShadowSharp = b;
        root.schedulePersist();
    }
    function setNiriShadowBehindWindow(v) {
        const b = !!v;
        if (b === root.niriShadowBehindWindow)
            return;
        root.niriShadowBehindWindow = b;
        root.schedulePersist();
    }
    function setTransparencyEnabled(v) {
        const b = !!v;
        if (b === root.transparencyEnabled)
            return;
        root.transparencyEnabled = b;
        root.schedulePersist();
    }
    function setTransparency(v) {
        const c = root.clampReal(v, root.transparencyMin, root.transparencyMax);
        if (Math.abs(c - root.transparency) < 0.005)
            return;
        root.transparency = c;
        root.schedulePersist();
    }
    function setTransparencyInner(v) {
        const b = !!v;
        if (b === root.transparencyInner)
            return;
        root.transparencyInner = b;
        root.schedulePersist();
    }
    function setBlurEnabled(v) {
        const b = !!v;
        if (b === root.blurEnabled)
            return;
        root.blurEnabled = b;
        root.schedulePersist();
    }
    function setBlurPasses(v) {
        const c = root.clampInt(v, root.blurPassesMin, root.blurPassesMax);
        if (c === root.blurPasses)
            return;
        root.blurPasses = c;
        root.schedulePersist();
    }
    function setBlurNoise(v) {
        const c = root.clampReal(v, root.blurNoiseMin, root.blurNoiseMax);
        if (Math.abs(c - root.blurNoise) < 0.0005)
            return;
        root.blurNoise = c;
        root.schedulePersist();
    }
    function setBlurSaturation(v) {
        const c = root.clampReal(v, root.blurSaturationMin, root.blurSaturationMax);
        if (Math.abs(c - root.blurSaturation) < 0.0005)
            return;
        root.blurSaturation = c;
        root.schedulePersist();
    }
    function setNiriBlurOffset(v) {
        const c = root.clampReal(v, root.niriBlurOffsetMin, root.niriBlurOffsetMax);
        if (Math.abs(c - root.niriBlurOffset) < 0.005)
            return;
        root.niriBlurOffset = c;
        root.schedulePersist();
    }
    function setHyprBlurSize(v) {
        const c = root.clampInt(v, root.hyprBlurSizeMin, root.hyprBlurSizeMax);
        if (c === root.hyprBlurSize)
            return;
        root.hyprBlurSize = c;
        root.schedulePersist();
    }
    function setHyprBlurContrast(v) {
        const c = root.clampReal(v, root.hyprBlurContrastMin, root.hyprBlurContrastMax);
        if (Math.abs(c - root.hyprBlurContrast) < 0.005)
            return;
        root.hyprBlurContrast = c;
        root.schedulePersist();
    }
    function setHyprBlurBrightness(v) {
        const c = root.clampReal(v, root.hyprBlurBrightnessMin, root.hyprBlurBrightnessMax);
        if (Math.abs(c - root.hyprBlurBrightness) < 0.005)
            return;
        root.hyprBlurBrightness = c;
        root.schedulePersist();
    }
    function setBarFloating(v) {
        const b = !!v;
        if (b === root.barFloating)
            return;
        root.barFloating = b;
        root.schedulePersist();
    }
    function setDynamicIslandMode(v) {
        const b = !!v;
        if (b === root.dynamicIslandMode)
            return;
        root.dynamicIslandMode = b;
        root.schedulePersist();
    }
    function setBarSideMargin(m) {
        const c = root.clampInt(m, root.barMarginMin, root.barMarginMax);
        if (c === root.barSideMargin)
            return;
        root.barSideMargin = c;
        root.schedulePersist();
    }
    function setBarTopGap(g) {
        const c = root.clampInt(g, root.barTopGapMin, root.barTopGapMax);
        if (c === root.barTopGap)
            return;
        root.barTopGap = c;
        root.schedulePersist();
    }
    function setRoundness(v) {
        const c = root.clampReal(v, root.roundnessMin, root.roundnessMax);
        if (Math.abs(c - root.roundness) < 0.005)
            return;
        root.roundness = c;
        root.schedulePersist();
    }
    function setBorderWidth(w) {
        const c = root.clampInt(w, root.borderMin, root.borderMax);
        if (c === root.borderWidth)
            return;
        root.borderWidth = c;
        root.schedulePersist();
    }
    // Add/remove one bypass rule (idempotent, persists). Read back through
    // `Settings.mullvadBypass` by the launcher and the mullvad bypass page.
    function setMullvadBypassEnabled(on) {
        if (root.mullvadBypassEnabled === !!on)
            return;
        root.mullvadBypassEnabled = !!on;
        root.schedulePersist();
    }

    // Rule keys compare case-insensitively and ignore a `.desktop` suffix:
    // rules have been written as a full id, a bare id, or an app name over
    // time, so "Alacritty" must still match "Alacritty.desktop". ONE
    // normalizer, used by the launcher marker, the wrap and the bypass page.
    function bypassKey(value) {
        return String(value === undefined || value === null ? "" : value)
            .trim().toLowerCase().replace(/\.desktop$/, "");
    }

    function mullvadBypassSet(id, on) {
        const key = root.bypassKey(id);
        if (key === "")
            return;
        const has = root.mullvadBypass.some(v => root.bypassKey(v) === key);
        if (!!on === has)
            return;
        // Drop EVERY variant of the rule, then store the canonical id: removing
        // only the exact string left an inert duplicate behind.
        const next = root.mullvadBypass.filter(v => root.bypassKey(v) !== key);
        if (on)
            next.push(id);
        root.mullvadBypass = next;
        root.schedulePersist();
    }

    function setBarBorderWidth(w) {
        const c = root.clampInt(w, root.borderMin, root.borderMax);
        if (c === root.barBorderWidth)
            return;
        root.barBorderWidth = c;
        root.schedulePersist();
    }

    // ── bar layout helpers ───────────────────────────────────────────────
    function barIds(zone) {
        if (zone === "left")
            return root.barLeft;
        if (zone === "center")
            return root.barCenter;
        if (zone === "right")
            return root.barRight;
        return [];
    }

    function barZoneOf(id) {
        if (root.barLeft.indexOf(id) >= 0)
            return "left";
        if (root.barCenter.indexOf(id) >= 0)
            return "center";
        if (root.barRight.indexOf(id) >= 0)
            return "right";
        return "";
    }

    function barEnabled(id) { return root.barZoneOf(id) !== ""; }

    // Move a widget into `zone` at `index` (-1/undefined = append), or
    // disable it with zone === "". Always removes it from the other zones, so a
    // widget can never be duplicated (BarWidgets is the same Repeater model the
    // bar renders from).
    function barMove(id, zone, index) {
        if (!BarWidgets.isKnown(id))
            return;
        let left = root.barLeft.filter(x => x !== id);
        let center = root.barCenter.filter(x => x !== id);
        let right = root.barRight.filter(x => x !== id);
        const target = zone === "left" ? left
            : zone === "center" ? center
            : zone === "right" ? right : null;
        if (target) {
            const i = (index === undefined || index < 0 || index > target.length)
                ? target.length : index;
            target.splice(i, 0, id);
        }
        root.barLeft = left;
        root.barCenter = center;
        root.barRight = right;
        root.schedulePersist();
    }

    // settings.json -> zones, keeping only known ids and drops duplicates.
    function applyBarLayout(data) {
        if (!data || (data.barLeft === undefined && data.barCenter === undefined
                && data.barRight === undefined))
            return;
        const seen = [];
        const take = (list) => {
            const out = [];
            if (Array.isArray(list)) {
                for (const id of list) {
                    if (BarWidgets.isKnown(id) && seen.indexOf(id) < 0) {
                        seen.push(id);
                        out.push(id);
                    }
                }
            }
            return out;
        };
        root.barLeft = take(data.barLeft);
        root.barCenter = take(data.barCenter);
        root.barRight = take(data.barRight);
    }

    function resetDefaults(): void {
        root.barHeight = root.barDefault;
        root.barTopGap = root.barTopGapDefault;
        root.barSideMargin = root.barMarginDefault;
        root.barLeft = ["workspaces", "media"];
        root.barCenter = ["taskbar"];
        root.barRight = ["tray", "keyboard", "notifications", "bluetooth",
            "network", "battery", "clock"];
        root.fontScale = 1.0;
        root.iconScale = 1.0;
        root.fontRegular = "Iosevka";
        root.fontFixed = "Iosevka Fixed";
        root.fontIcons = "IosevkaTerm Nerd Font";
        root.animationsEnabled = true;
        root.shadowsEnabled = true;
        root.shadowSoftness = 14;
        root.shadowSpread = 2;
        root.shadowOffsetX = 0;
        root.shadowOffsetY = 0;
        root.hyprShadowRenderPower = 3;
        root.hyprShadowScale = 1.0;
        root.hyprShadowSharp = false;
        root.niriShadowBehindWindow = true;
        root.transparencyEnabled = true;
        root.transparency = 0.25;
        root.transparencyInner = false;
        root.blurEnabled = true;
        root.blurPasses = 5;
        root.blurNoise = 0.0;
        root.blurSaturation = 1.0;
        root.niriBlurOffset = 0.0;
        root.hyprBlurSize = 4;
        root.hyprBlurContrast = 0.8916;
        root.hyprBlurBrightness = 1.0;
        root.barFloating = true;
        root.dynamicIslandMode = false;
        root.cornersEnabled = true;
        root.roundness = 1.0;
        root.bordersEnabled = true;
        root.borderWidth = 1;
        root.barBorderWidth = 1;
        root.borderOpacity = true;
        root.niriGaps = false;
        root.schedulePersist();
    }

    function toJson(): string {
        return JSON.stringify({
            barHeight: root.barHeight,
            barSideMargin: root.barSideMargin,
            barLeft: root.barLeft,
            barCenter: root.barCenter,
            barRight: root.barRight,
            fontScale: root.fontScale,
            iconScale: root.iconScale,
            fontRegular: root.fontRegular,
            fontFixed: root.fontFixed,
            fontIcons: root.fontIcons,
            animationsEnabled: root.animationsEnabled,
            shadowsEnabled: root.shadowsEnabled,
            shadowSoftness: root.shadowSoftness,
            shadowSpread: root.shadowSpread,
            shadowOffsetX: root.shadowOffsetX,
            shadowOffsetY: root.shadowOffsetY,
            hyprShadowRenderPower: root.hyprShadowRenderPower,
            hyprShadowScale: root.hyprShadowScale,
            hyprShadowSharp: root.hyprShadowSharp,
            niriShadowBehindWindow: root.niriShadowBehindWindow,
            transparencyEnabled: root.transparencyEnabled,
            transparency: root.transparency,
            transparencyInner: root.transparencyInner,
            blurEnabled: root.blurEnabled,
            blurPasses: root.blurPasses,
            blurNoise: root.blurNoise,
            blurSaturation: root.blurSaturation,
            niriBlurOffset: root.niriBlurOffset,
            hyprBlurSize: root.hyprBlurSize,
            hyprBlurContrast: root.hyprBlurContrast,
            hyprBlurBrightness: root.hyprBlurBrightness,
            barFloating: root.barFloating,
            barTopGap: root.barTopGap,
            dynamicIslandMode: root.dynamicIslandMode,
            cornersEnabled: root.cornersEnabled,
            roundness: root.roundness,
            bordersEnabled: root.bordersEnabled,
            borderWidth: root.borderWidth,
            barBorderWidth: root.barBorderWidth,
            borderOpacity: root.borderOpacity,
            niriGaps: root.niriGaps,
            mullvadBypass: root.mullvadBypass,
            mullvadBypassEnabled: root.mullvadBypassEnabled,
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
        root.applyBarLayout(data);
        if (typeof data.barSideMargin === "number")
            root.barSideMargin = root.clampInt(data.barSideMargin, root.barMarginMin, root.barMarginMax);
        if (typeof data.barTopGap === "number")
            root.barTopGap = root.clampInt(data.barTopGap, root.barTopGapMin, root.barTopGapMax);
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
        if (typeof data.shadowSoftness === "number")
            root.shadowSoftness = root.clampInt(data.shadowSoftness,
                root.shadowSoftnessMin, root.shadowSoftnessMax);
        if (typeof data.shadowSpread === "number")
            root.shadowSpread = root.clampInt(data.shadowSpread,
                root.shadowSpreadMin, root.shadowSpreadMax);
        if (typeof data.shadowOffsetX === "number")
            root.shadowOffsetX = root.clampInt(data.shadowOffsetX,
                root.shadowOffsetMin, root.shadowOffsetMax);
        if (typeof data.shadowOffsetY === "number")
            root.shadowOffsetY = root.clampInt(data.shadowOffsetY,
                root.shadowOffsetMin, root.shadowOffsetMax);
        if (typeof data.hyprShadowRenderPower === "number")
            root.hyprShadowRenderPower = root.clampInt(data.hyprShadowRenderPower,
                root.hyprShadowRenderPowerMin, root.hyprShadowRenderPowerMax);
        if (typeof data.hyprShadowScale === "number")
            root.hyprShadowScale = root.clampReal(data.hyprShadowScale,
                root.hyprShadowScaleMin, root.hyprShadowScaleMax);
        if (typeof data.hyprShadowSharp === "boolean")
            root.hyprShadowSharp = data.hyprShadowSharp;
        if (typeof data.niriShadowBehindWindow === "boolean")
            root.niriShadowBehindWindow = data.niriShadowBehindWindow;
        if (typeof data.transparencyEnabled === "boolean")
            root.transparencyEnabled = data.transparencyEnabled;
        if (typeof data.transparency === "number")
            root.transparency = root.clampReal(data.transparency,
                root.transparencyMin, root.transparencyMax);
        if (typeof data.transparencyInner === "boolean")
            root.transparencyInner = data.transparencyInner;
        // Migration: the blur switch used to be compositor-only (`niriBlur`).
        if (typeof data.blurEnabled === "boolean")
            root.blurEnabled = data.blurEnabled;
        else if (typeof data.niriBlur === "boolean")
            root.blurEnabled = data.niriBlur;
        if (typeof data.blurPasses === "number")
            root.blurPasses = root.clampInt(data.blurPasses,
                root.blurPassesMin, root.blurPassesMax);
        if (typeof data.blurNoise === "number")
            root.blurNoise = root.clampReal(data.blurNoise,
                root.blurNoiseMin, root.blurNoiseMax);
        if (typeof data.blurSaturation === "number")
            root.blurSaturation = root.clampReal(data.blurSaturation,
                root.blurSaturationMin, root.blurSaturationMax);
        if (typeof data.niriBlurOffset === "number")
            root.niriBlurOffset = root.clampReal(data.niriBlurOffset,
                root.niriBlurOffsetMin, root.niriBlurOffsetMax);
        if (typeof data.hyprBlurSize === "number")
            root.hyprBlurSize = root.clampInt(data.hyprBlurSize,
                root.hyprBlurSizeMin, root.hyprBlurSizeMax);
        if (typeof data.hyprBlurContrast === "number")
            root.hyprBlurContrast = root.clampReal(data.hyprBlurContrast,
                root.hyprBlurContrastMin, root.hyprBlurContrastMax);
        if (typeof data.hyprBlurBrightness === "number")
            root.hyprBlurBrightness = root.clampReal(data.hyprBlurBrightness,
                root.hyprBlurBrightnessMin, root.hyprBlurBrightnessMax);
        if (typeof data.barFloating === "boolean")
            root.barFloating = data.barFloating;
        if (typeof data.dynamicIslandMode === "boolean")
            root.dynamicIslandMode = data.dynamicIslandMode;
        if (typeof data.roundness === "number")
            root.roundness = root.clampReal(data.roundness, root.roundnessMin, root.roundnessMax);
        if (typeof data.bordersEnabled === "boolean")
            root.bordersEnabled = data.bordersEnabled;
        // Migration: very old settings.json only had panelBorderWidth for the
        // panel/niri width (barBorderWidth keeps its old meaning: the bar's).
        if (typeof data.borderWidth === "number")
            root.borderWidth = root.clampInt(data.borderWidth, root.borderMin, root.borderMax);
        else if (typeof data.panelBorderWidth === "number" && data.panelBorderWidth > 0)
            root.borderWidth = root.clampInt(data.panelBorderWidth, root.borderMin, root.borderMax);
        if (typeof data.barBorderWidth === "number")
            root.barBorderWidth = root.clampInt(data.barBorderWidth, root.borderMin, root.borderMax);
        if (typeof data.borderOpacity === "boolean")
            root.borderOpacity = data.borderOpacity;
        if (typeof data.niriGaps === "boolean")
            root.niriGaps = data.niriGaps;
        // Migration: rounding used to have a niri-only toggle.
        if (typeof data.cornersEnabled === "boolean")
            root.cornersEnabled = data.cornersEnabled;
        else if (typeof data.niriCorners === "boolean")
            root.cornersEnabled = data.niriCorners;
        if (Array.isArray(data.mullvadBypass))
            root.mullvadBypass = data.mullvadBypass.filter(v => typeof v === "string");
        if (typeof data.mullvadBypassEnabled === "boolean")
            root.mullvadBypassEnabled = data.mullvadBypassEnabled;
    }

    function schedulePersist() {
        persistTimer.restart();
    }

    function persistNow() {
        const json = root.toJson();
        root.lastSent = json;
        if (ctl.connected) {
            ctl.write("settings.set\t" + json + "\n");
            ctl.flush();
            return;
        }
        // Dead daemon (the shell does not revive it — see AGENTS.md): fall back
        // to the one-shot CLI so a crash never makes settings stop saving.
        if (writer.running) {
            persistTimer.restart();
            return;
        }
        writer.command = [root.qsnative, "settings", "set", json];
        writer.running = true;
    }

    function applyExternal(json) {
        const t = String(json || "").trim();
        if (t === "" || t === root.lastSent)
            return;
        root.applyJson(t);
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
        onTriggered: root.persistNow()
    }

    Socket {
        id: ctl
        path: root.controlSock
        connected: false

        parser: SplitParser {
            onRead: line => {
                if (line.startsWith("state\t"))
                    root.applyExternal(line.slice(6));
                else if (line.startsWith("err\t"))
                    console.warn("Settings: control: " + line.slice(4));
            }
        }

        onError: ctlRetry.restart()
    }

    // The daemon starts at Startup.warm; retry until the connection sticks.
    Timer {
        id: ctlRetry
        interval: 1500
        repeat: true
        running: !ctl.connected && Startup.daemonReady
        onTriggered: {
            if (!ctl.connected)
                ctl.connected = true;
        }
    }

    // Only a disconnected control socket uses this (see persistNow).
    Process {
        id: writer
        command: ["true"]
        running: false
    }

    // FIRST-FRAME ONLY (FileView, no fork): settings are needed for the very
    // first bar frame, so this must not wait on a process spawn. NO
    // `watchChanges` on purpose — the daemon owns the watch
    // (`settings::watch`, inotify on the directory) and pushes every later
    // change here as `state`, so the file has exactly one observer.
    FileView {
        id: settingsFile
        path: (Quickshell.env("HOME") || "") + "/.config/quickshell/settings.json"
        onLoaded: {
            const t = this.text().trim();
            if (t !== "")
                root.applyExternal(t);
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
    }
}
