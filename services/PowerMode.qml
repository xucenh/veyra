pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services

// One power-mode switch with three effects:
//
//  1. power-profiles-daemon, via PowerProfiles (maps to the ACPI
//     platform_profile on this machine).
//  2. niri: rewrite `<niri>/power/active.kdl` and
//     `<niri>/decorations/active.kdl` (one-line includes). niri watches the
//     files it loaded and config.kdl includes both, so the compositor reloads
//     BY ITSELF — no IPC from here. The three power/*.kdl and the two
//     decorations/{rounded,square}.kdl stay the content; the active.kdl files
//     only pick one.
//  3. quickshell itself: power-saver flips the same two switches the settings
//     window uses (Settings.shadowsEnabled / animationsEnabled) off, restoring
//     the previous values when leaving the mode; the square decoration pins the
//     bar to the top edge (Settings.floatLocked) and unlocks it again on
//     rounded.
//
// Two independent selections:
//   mode    power-saver | balanced | performance   (ACPI + power/*.kdl)
//   decor   square | rounded                       (decorations/*.kdl + bar)
// The panel labels the decor choice per mode:
//   power-saver  ultra power saver (square) / moderate (rounded)
//   balanced     productivity (square) / normal (rounded)
//   performance  hard gaming (square) / smooth (rounded)
//  Hard gaming also runs niri's POWER-SAVER config (`PowerMode.niriMode` =
//  `power-saver` when mode is performance AND decor is square): compositor
//  animations/shadow burn GPU for no gameplay value, while p-p-d stays in
//  performance. So the include written to power/active.kdl is `niriMode`, not
//  `mode` — every other combination uses the mode word.
//
// Both are persisted as one word, in ~/.cache/power-mode (the file the session
// script reads at login) and ~/.cache/power-decor. Nothing here polls: state is
// read once (FileView, first-frame friendly) and written only on a change.
Singleton {
    id: root

    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string cacheDir: Quickshell.env("XDG_CACHE_HOME") || root.home + "/.cache"
    readonly property string statePath: root.cacheDir + "/power-mode"
    readonly property string decorPath: root.cacheDir + "/power-decor"
    readonly property string niriPowerDir: root.home + "/.config/niri/power"
    readonly property string niriDecorDir: root.home + "/.config/niri/decorations"
    readonly property string activeConfigPath: root.niriPowerDir + "/active.kdl"
    readonly property string activeDecorPath: root.niriDecorDir + "/active.kdl"

    readonly property var modes: ["power-saver", "balanced", "performance"]

    // Single source of truth for the UI (power panel + control center).
    property string mode: "balanced"
    readonly property bool saver: root.mode === "power-saver"

    // Square = zero gaps + square window corners, so the bar must hug the top
    // edge too.
    property string decor: "rounded"
    readonly property bool square: root.decor === "square"

    // The two profile labels of a mode: [square/decor-heavy, rounded].
    // Hard gaming (performance + square) runs the POWER-SAVER settings on BOTH
    // sides: niri's config (compositor animations/shadow cost GPU for zero
    // gameplay value) and the shell's own shadow/animation switches. p-p-d still
    // gets performance, so the hardware is not held back.
    readonly property bool hardGaming: root.mode === "performance" && root.square
    readonly property string niriMode: root.hardGaming ? "power-saver" : root.mode
    // "Lite" = everything except the platform profile is minimised.
    readonly property bool lite: root.saver || root.hardGaming

    function profileNames(m: string): var {
        switch (m) {
        case "power-saver": return ["ultra power saver", "moderate"];
        case "performance": return ["hard gaming", "smooth"];
        default: return ["productivity", "normal"];
        }
    }

    // ── appearance values captured on entry ──────────────────────────────
    // When the shell STARTS in the constrained state they stay at the defaults:
    // the flags already in settings.json were written by that same state and
    // carry no user intent. Ceiling: deliberately disabled shadows/animations
    // and a deliberately sticky bar survive a power-saver/square round trip
    // only when the switch happens in this session. Upgrade: persist the
    // captured values next to the mode.
    property bool _savedShadows: true
    property bool _savedAnimations: true
    property bool _overridden: false
    property bool _savedFloating: true
    property bool _floatingLocked: false
    // A write is queued behind the running writer.
    property bool _pending: false

    function profileOf(m: string): int {
        switch (m) {
        case "power-saver": return PowerProfile.PowerSaver;
        case "performance": return PowerProfile.Performance;
        default: return PowerProfile.Balanced;
        }
    }

    function modeOfProfile(p: int): string {
        switch (p) {
        case PowerProfile.PowerSaver: return "power-saver";
        case PowerProfile.Performance: return "performance";
        default: return "balanced";
        }
    }

    // power-saver -> balanced -> performance -> power-saver, skipping
    // performance when the platform does not expose it.
    function cycle(): void {
        if (root.mode === "power-saver")
            root.set("balanced");
        else if (root.mode === "balanced")
            root.set(PowerProfiles.hasPerformanceProfile ? "performance" : "power-saver");
        else
            root.set("power-saver");
    }

    function set(m: string): void {
        if (root.modes.indexOf(m) < 0 || m === root.mode)
            return;
        root.mode = m;
        root.applySelf(false);
        if (PowerProfiles.profile !== root.profileOf(m))
            PowerProfiles.profile = root.profileOf(m);
        root.persist();
    }

    function setDecor(d: string): void {
        if ((d !== "square" && d !== "rounded") || d === root.decor)
            return;
        root.decor = d;
        root.applySelf(false);
        root.persist();
    }

    // ── quickshell side ──────────────────────────────────────────────────
    function applySelf(boot: bool): void {
        if (root.lite) {
            if (!root._overridden) {
                if (!boot) {
                    root._savedShadows = Settings.shadowsEnabled;
                    root._savedAnimations = Settings.animationsEnabled;
                }
                root._overridden = true;
            }
            Settings.setShadowsEnabled(false);
            Settings.setAnimationsEnabled(false);
        } else if (root._overridden) {
            Settings.setShadowsEnabled(root._savedShadows);
            Settings.setAnimationsEnabled(root._savedAnimations);
            root._overridden = false;
        }

        if (root.square) {
            if (!root._floatingLocked) {
                if (!boot)
                    root._savedFloating = Settings.barFloating;
                root._floatingLocked = true;
            }
            // Force sticky BEFORE locking: setBarFloating() ignores calls
            // while floatLocked is true (that guard is for the user's toggles).
            Settings.setBarFloating(false);
            Settings.floatLocked = true;
        } else if (root._floatingLocked) {
            Settings.floatLocked = false;
            Settings.setBarFloating(root._savedFloating);
            root._floatingLocked = false;
        }
    }

    // Adopt an externally driven profile change (daemon, `powerprofilesctl`,
    // another shell) so the panel never lies about the active mode. set()
    // returns early when the mode already matches, so there is no feedback
    // loop with the write above.
    Connections {
        target: PowerProfiles

        function onProfileChanged() {
            const m = root.modeOfProfile(PowerProfiles.profile);
            if (m !== root.mode)
                root.set(m);
        }
    }

    // The settings file and these state files load concurrently, so a boot in
    // power-saver/square can be overwritten by settings.json's stored values.
    // Idempotent re-apply once the first frames are up.
    Connections {
        target: Startup

        function onWarmChanged() {
            if (Startup.warm)
                root.applySelf(true);
        }
    }

    // ── persisted state ──────────────────────────────────────────────────
    FileView {
        id: stateView

        path: root.statePath
        onLoaded: root.gotMode(this.text())
        // Missing file (fresh cache): treat as the default mode.
        onLoadFailed: root.gotMode("")
    }

    FileView {
        id: decorView

        path: root.decorPath
        onLoaded: root.gotDecor(this.text())
        onLoadFailed: root.gotDecor("")
    }

    function gotMode(text: string): void {
        const m = String(text).trim();
        root.mode = root.modes.indexOf(m) < 0 ? "balanced" : m;
        root.ready();
    }

    function gotDecor(text: string): void {
        const d = String(text).trim();
        root.decor = (d === "square" || d === "rounded") ? d : "rounded";
        root.ready();
    }

    // Both files land asynchronously; apply + rewrite only once both are known,
    // so neither default can clobber the other's stored value.
    property int _loaded: 0
    function ready(): void {
        root._loaded++;
        if (root._loaded < 2)
            return;
        root.applySelf(true);
        if (PowerProfiles.profile !== root.profileOf(root.mode))
            PowerProfiles.profile = root.profileOf(root.mode);
        // Reconcile the include files with the state (they drift if any of them
        // was edited by hand); niri's config watcher applies the result.
        root.persist();
    }

    function persist(): void {
        if (writer.running) {
            root._pending = true;
            return;
        }
        // Both words come from whitelists above: no quoting hazards.
        writer.command = ["sh", "-c",
            "printf '%s\\n' '" + root.mode + "' > " + root.statePath
            + " && mkdir -p " + root.niriPowerDir + " " + root.niriDecorDir
            + " && printf 'include \"%s.kdl\"\\n' '" + root.niriMode + "' > " + root.activeConfigPath
            + " && printf '%s\\n' '" + root.decor + "' > " + root.decorPath
            + " && printf 'include \"%s.kdl\"\\n' '" + root.decor + "' > " + root.activeDecorPath];
        writer.running = true;
    }

    Process {
        id: writer

        running: false
        onExited: {
            if (root._pending) {
                root._pending = false;
                root.persist();
            }
        }
    }
}
