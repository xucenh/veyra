pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services

// One power-mode switch with three effects:
//
//  1. power-profiles-daemon, via PowerProfiles (the ACPI platform_profile).
//     The daemon persists the profile itself, so it is also where `mode` is
//     restored from at boot — there is no mode file here.
//  2. niri: through services/NiriLook.qml, which owns the 8 look toggles in
//     ~/.config/niri/<folder>/active.kdl. The `decor` profile writes a SET of
//     them (square = flush layout, rounded = gapped + rounded windows), and the
//     "lite" state additionally zeroes shadows and animations —
//     Settings.shadowsEnabled / animationsEnabled each cover the shell AND niri.
//  3. quickshell itself: lite flips the same switches the settings window uses
//     (Settings.shadowsEnabled and animationsEnabled — both cover niri too)
//     animation toggles) off, restoring the captured values on the way out; the
//     square profile pins the bar to the top edge (Settings.floatLocked) and
//     unlocks it again on rounded.
//
// Two independent selections:
//   mode    power-saver | balanced | performance   (p-p-d)
//   decor   square | rounded                       (niri look preset + bar)
// The panel labels the decor choice per mode:
//   power-saver  ultra power saver (square) / moderate (rounded)
//   balanced     productivity (square) / normal (rounded)
//   performance  ultra performance (square) / smooth (rounded)
// ULTRA PERFORMANCE (performance + square) runs the "lite" state: compositor and
// shell animations/shadows cost GPU for no gameplay value, while p-p-d still
// gets performance, so the hardware is not held back.
Singleton {
    id: root

    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string cacheDir: Quickshell.env("XDG_CACHE_HOME") || root.home + "/.cache"
    readonly property string decorPath: root.cacheDir + "/power-decor"

    readonly property var modes: ["power-saver", "balanced", "performance"]

    // Single source of truth for the UI (power panel + control center).
    property string mode: "balanced"
    readonly property bool saver: root.mode === "power-saver"

    // Square = flush layout + square windows, so the bar must hug the top edge.
    property string decor: "rounded"
    readonly property bool square: root.decor === "square"

    readonly property bool ultraPerformance: root.mode === "performance" && root.square
    // "Lite" = everything except the platform profile is minimised.
    readonly property bool lite: root.saver || root.ultraPerformance

    function profileNames(m: string): var {
        switch (m) {
        case "power-saver": return ["ultra power saver", "moderate"];
        case "performance": return ["ultra performance", "smooth"];
        default: return ["productivity", "normal"];
        }
    }

    // ── appearance values captured on entry ──────────────────────────────
    // When the shell STARTS in the constrained state they stay at the defaults:
    // the flags already in settings.json were written by that same state and
    // carry no user intent. Ceiling: deliberately disabled shadows/animations
    // and a deliberately sticky bar survive a power-saver/square round trip
    // only when the switch happens in this session.
    property bool _savedAnimations: true
    // Border opacity IS restored (unlike shadows): the user's choice in the
    // settings window survives a power-saver / ultra-performance round trip.
    property bool _savedBorderOpacity: true
    property bool _overridden: false
    // Square profiles untick the SAME "rounded corners" checkbox the settings
    // window owns (Settings.cornersEnabled), which is shell Radii.* AND niri's
    // geometry-corner-radius at once. No radius lock, no separate radius path.
    property bool _savedCorners: true
    property bool _savedFloating: true
    property bool _floatingLocked: false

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
    }

    function setDecor(d: string): void {
        if ((d !== "square" && d !== "rounded") || d === root.decor)
            return;
        root.decor = d;
        // Presets rewrite the niri toggles; at boot they are NOT applied so a
        // hand-tuned settings.json is never overwritten by a stale preset.
        NiriLook.applyPreset(d);
        root.applySelf(false);
        decorWriter.command = ["sh", "-c",
            "printf '%s\\n' '" + root.decor + "' > " + root.decorPath];
        decorWriter.running = true;
    }

    // ── applied state ────────────────────────────────────────────────────
    // SHADOWS ARE NEVER RESTORED. A profile may switch them OFF (lite) and that
    // is final: leaving the profile does not bring them back, because the
    // captured value was usually "on" only because an earlier profile had
    // already zeroed it — restoring it made the bar/panels pop a
    // RectangularShadow on every profile change. BORDER OPACITY *is*
    // captured/restored (see _savedBorderOpacity): it is a deliberate user
    // choice, so balanced -> saver -> balanced returns to what the user had.
    function applySelf(boot: bool): void {
        if (root.lite) {
            if (!root._overridden) {
                if (!boot) {
                    root._savedAnimations = Settings.animationsEnabled;
                    root._savedBorderOpacity = Settings.borderOpacity;
                }
                root._overridden = true;
            }
            Settings.setShadowsEnabled(false);
            Settings.setAnimationsEnabled(false);
            // Solid borders instead of the translucent hairline (shell +
            // niri, see NiriLook.alphaOf). Captured above and restored below.
            Settings.borderOpacity = false;
            Settings.schedulePersist();
        } else if (root._overridden) {
            Settings.setAnimationsEnabled(root._savedAnimations);
            Settings.borderOpacity = root._savedBorderOpacity;
            Settings.schedulePersist();
            root._overridden = false;
        }

        if (root.square) {
            if (!root._floatingLocked) {
                if (!boot) {
                    root._savedFloating = Settings.barFloating;
                    root._savedCorners = Settings.cornersEnabled;
                }
                root._floatingLocked = true;
            }
            // Sharp everywhere: flipping cornersEnabled is exactly what the
            // settings checkbox does (Radii.* AND niri's radius read
            // effectiveRoundness, which is 0 while it is off). The stored
            // roundness survives, so leaving the profile returns the old shape.
            Settings.cornersEnabled = false;
            Settings.schedulePersist();
            // Force sticky BEFORE locking: setBarFloating() ignores calls
            // while floatLocked is true (that guard is for the user's toggles).
            Settings.setBarFloating(false);
            Settings.floatLocked = true;
        } else if (root._floatingLocked) {
            Settings.floatLocked = false;
            Settings.setBarFloating(root._savedFloating);
            Settings.cornersEnabled = root._savedCorners;
            Settings.schedulePersist();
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

    // settings.json and the decor file load concurrently, so a boot in
    // power-saver/square can be overwritten by settings.json's stored values.
    // Idempotent re-apply once the first frames are up.
    Connections {
        target: Startup

        function onWarmChanged() {
            if (Startup.warm) {
                root.syncMode();
                root.applySelf(true);
            }
        }
    }

    // p-p-d may already be in power-saver when the shell starts, and it emits
    // nothing for a value it never changed: adopt the profile once the first
    // frames are up.
    function syncMode(): void {
        const m = root.modeOfProfile(PowerProfiles.profile);
        if (m !== root.mode)
            root.mode = m;
    }

    // The decor profile is the only thing here that settings.json cannot
    // reconstruct (it stores the individual niri toggles, not which preset
    // produced them).
    FileView {
        id: decorView

        path: root.decorPath
        onLoaded: root.gotDecor(this.text())
        onLoadFailed: root.gotDecor("")
    }

    function gotDecor(text: string): void {
        const d = String(text).trim();
        root.decor = (d === "square" || d === "rounded") ? d : "rounded";
        root.applySelf(true);
    }

    Process {
        id: decorWriter

        running: false
    }
}
