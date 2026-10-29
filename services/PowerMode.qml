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
//  2. niri: rewrite `<niri>/power/active.kdl` (a one-line `include`) and run
//     `niri msg action reload-config`. niri re-reads the path it was STARTED
//     with, so the session must start with `-c .../power/active.kdl` — the
//     three power/*.kdl files stay the per-mode content, active.kdl only picks
//     one. This file is the whole "apply at runtime" mechanism.
//  3. quickshell itself: power-saver flips the same two switches the settings
//     window uses (Settings.shadowsEnabled / animationsEnabled) off, and
//     restores the previous values when leaving the mode.
//
// The mode is persisted as one word in ~/.cache/power-mode — the file the
// session script reads at login — so a reboot comes back in the same mode.
// Nothing here runs on a timer: state is read once (FileView, first-frame
// friendly) and written only on an actual change.
Singleton {
    id: root

    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string statePath: (Quickshell.env("XDG_CACHE_HOME") || root.home + "/.cache")
        + "/power-mode"
    readonly property string niriPowerDir: root.home + "/.config/niri/power"
    readonly property string activeConfigPath: root.niriPowerDir + "/active.kdl"

    readonly property var modes: ["power-saver", "balanced", "performance"]

    // Single source of truth for the UI (power panel + control center).
    property string mode: "balanced"
    readonly property bool saver: root.mode === "power-saver"

    // Appearance values captured when entering power-saver, restored on the way
    // out. When the shell STARTS in power-saver they are the "on" defaults: the
    // flags already in settings.json were written by a previous power-saver run
    // and carry no user intent. Ceiling: deliberately-disabled shadows from a
    // non-saver session are restored only if the switch happens in this
    // session. Upgrade: persist the two values next to the mode.
    property bool _savedShadows: true
    property bool _savedAnimations: true
    property bool _overridden: false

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
        root.applySelf(m, false);
        // Writing the file and reloading niri are one gesture: reload must see
        // the new active.kdl, so it runs when the writer exits.
        root.persist(m);
    }

    // ── quickshell side ──────────────────────────────────────────────────
    function applySelf(m: string, boot: boolean): void {
        if (m === "power-saver") {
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
    }

    // Adopt an externally driven profile change (daemon, `powerprofilesctl`,
    // another session) so the panel never lies about the active mode. set()
    // early-returns when the mode already matches, so no feedback loop.
    Connections {
        target: PowerProfiles

        function onProfileChanged() {
            const m = root.modeOfProfile(PowerProfiles.profile);
            if (m !== root.mode)
                root.set(m);
        }
    }

    // ── persisted state ──────────────────────────────────────────────────
    FileView {
        id: stateView

        path: root.statePath
        onLoaded: {
            const m = this.text().trim();
            if (root.modes.indexOf(m) < 0) {
                // Missing/garbled file: balanced, and write the file so the
                // login script stops failing on it.
                root.mode = "balanced";
                root.persist("balanced");
                return;
            }
            root.mode = m;
            root.applySelf(m, true);
            PowerProfiles.profile = root.profileOf(m);
            // Reconcile the include file with the mode (the two can drift if
            // the mode file was edited by hand) and re-apply niri's config.
            root.persist(m);
        }
    }

    function persist(m: string): void {
        if (writer.running) {
            writer.restart();
            return;
        }
        // Whitelisted `m`: no quoting hazards.
        writer.command = ["sh", "-c",
            "printf '%s\\n' '" + m + "' > " + root.statePath
            + " && mkdir -p " + root.niriPowerDir
            + " && printf 'include \"%s.kdl\"\\n' '" + m + "' > " + root.activeConfigPath];
        writer.running = true;
    }

    Process {
        id: writer

        property string mode: root.mode
        running: false
        onExited: {
            // niri only: `niri msg` does not exist on Hyprland, and reloading
            // is meaningless there (no consumer of the power/*.kdl files).
            if (Session.isNiri && !reloader.running)
                reloader.running = true;
        }
    }

    Process {
        id: reloader

        command: ["niri", "msg", "action", "reload-config"]
        running: false
        onExited: (code, status) => {
            if (code !== 0)
                console.warn("PowerMode: niri reload-config failed (" + code + ")");
        }
    }
}
