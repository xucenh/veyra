pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.services

// One power-mode switch. It owns exactly two things:
//
//  1. power-profiles-daemon, via PowerProfiles (the ACPI platform_profile).
//     The daemon persists the profile itself, so it is also where `mode` is
//     restored from at boot — there is no mode file here.
//  2. the mode's appearance PROFILES, owned by services/Profiles.qml: a mode
//     switch applies that mode's first profile (or the built-in mode defaults
//     when the mode has no profiles at all). The look itself lives in
//     quickshell.db + settings.json; this service only decides WHICH profile.
//
// Boot deliberately applies nothing: selecting a profile writes it into
// settings.json, and settings.json is what the shell restores at startup. A
// profile is a preset, not a second layer.
//
// Power-saver's GPU effects lockdown is NOT here either: it belongs to the
// profiles (every power-saver profile is forced off for shadows, blur and
// transparency; animations stay profile-controlled, see Profiles.qml).
Singleton {
    id: root

    readonly property var modes: ["power-saver", "balanced", "performance"]

    // SVG icon dir (icons/power/): power panel rows and the control-center
    // tile use file paths, not glyphs.
    readonly property string iconDir: Quickshell.shellDir + "/icons/power"

    function modeIcon(m: string): string {
        switch (m) {
        case "power-saver": return root.iconDir + "/power-saver.svg";
        case "performance": return root.iconDir + "/power-performance.svg";
        }
        return root.iconDir + "/power-balanced.svg";
    }

    // Single source of truth for the UI (power panel + control center).
    property string mode: "balanced"
    readonly property bool saver: root.mode === "power-saver"

    // Set once Startup.warm runs: before that, external p-p-d changes only
    // update the label; they must never overwrite settings.json at boot.
    property bool _ready: false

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
        // Applies the mode's first profile (or its defaults) — a mode switch
        // changes the look.
        if (root._ready)
            Profiles.activateMode(m);
        if (PowerProfiles.profile !== root.profileOf(m))
            PowerProfiles.profile = root.profileOf(m);
    }

    // Adopt an externally driven profile change (daemon, `powerprofilesctl`,
    // another shell) so the panel never lies about the active mode. `set()`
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

    Connections {
        target: Startup

        function onWarmChanged() {
            if (!Startup.warm)
                return;
            root._ready = true;
            root.syncMode();
            Profiles.ensureLoaded();
            if (root.mode === "power-saver")
                Profiles.applySaverLock();
        }
    }

    // p-p-d may already be in power-saver when the shell starts, and it emits
    // nothing for a value it never changed: adopt the profile once the first
    // frames are up — WITHOUT touching settings.json (boot = restore only).
    function syncMode(): void {
        const m = root.modeOfProfile(PowerProfiles.profile);
        if (m !== root.mode)
            root.mode = m;
    }
}
