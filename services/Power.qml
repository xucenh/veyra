pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Fan control via the external `openomen` helper. Quickshell has no fan API, so
// this shells out. Reads (`openomen fan status`) need no privileges; writes go
// through the NOPASSWD sudoers rule for /usr/local/bin/openomen.
//
// No polling: `openomen fan status` forks a whole interpreter, so it runs once
// when the panel opens (to learn the current mode) and once after each set.
Singleton {
    id: root

    // ── Fan ──────────────────────────────────────────────────────────────
    property bool fanMax: false       // true = max RPM (manual), false = auto (BIOS)
    property bool fanReady: false     // first successful status read
    property bool fanBusy: false      // a set command is in flight

    readonly property string fanStatusText: fanMax ? "max" : "auto"

    // ── Battery icons (icons/battery/) ───────────────────────────────
    // Pattern: battery-<level>.svg / battery-charging-<level>.svg with
    // levels 5/15/35/50/75/90/95/100, plus battery-unknown.svg (no device).
    // On AC idle (not charging) shows battery-charging-100.svg.
    // Mirrors NetStatus.wifiIcon().
    readonly property string iconDir: Quickshell.shellDir + "/icons/battery"

    // Bucket 0..100 pct into the nearest level at or above it.
    function batteryLevel(pct: real): int {
        if (pct <= 5)
            return 5;
        if (pct <= 15)
            return 15;
        if (pct <= 35)
            return 35;
        if (pct <= 50)
            return 50;
        if (pct <= 75)
            return 75;
        if (pct <= 90)
            return 90;
        if (pct <= 95)
            return 95;
        return 100;
    }

    function batteryIcon(pct: real, charging: bool, onAc: bool, ready: bool): string {
        if (!ready)
            return iconDir + "/battery-unknown.svg";
        if (onAc && !charging)
            return iconDir + "/battery-charging-100.svg";
        const prefix = charging ? "battery-charging-" : "battery-";
        return iconDir + "/" + prefix + batteryLevel(pct) + ".svg";
    }

    // ── Power profiles (native Quickshell API) ───────────────────────────
    // Quickshell.Services.UPower.PowerProfiles drives power-profiles-daemon,
    // which on this machine maps straight to the ACPI platform_profile.
    // Exposed here so the panel has a single service to talk to.

    // ── Processes ────────────────────────────────────────────────────────
    Process {
        id: statusProc
        command: ["openomen", "fan", "status"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyFanStatus(this.text)
        }
    }

    Process {
        id: setProc
        property string target: "auto"
        command: ["sudo", "-n", "/usr/local/bin/openomen", "fan", target]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.fanBusy = false
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (this.text.trim().length > 0)
                    console.warn("Power: fan set failed: " + this.text.trim());
            }
        }
        onExited: {
            root.fanBusy = false;
            root.refresh();
        }
    }

    // One status read to learn the current mode (needed to toggle the right
    // way). No periodic polling: `openomen fan status` forks a process and
    // would burn CPU. RPM is deliberately not tracked.
    function refresh() {
        if (!statusProc.running)
            statusProc.running = true;
    }

    function startWatch() {
        root.refresh();
    }

    function stopWatch() {
        if (statusProc.running)
            statusProc.running = false;
    }

    function setFanMax(value) {
        root.fanBusy = true;
        setProc.target = value ? "max" : "auto";
        if (!setProc.running)
            setProc.running = true;
    }

    // `openomen fan status` output:
    //   Fan Status:       Auto (BIOS control)   |   Max (Manual control)
    function applyFanStatus(out) {
        const lines = out.split("\n");
        for (const line of lines) {
            const l = line.trim();
            if (l.startsWith("Fan Status:")) {
                const val = l.slice(l.indexOf(":") + 1).trim().toLowerCase();
                root.fanMax = val.startsWith("max");
                root.fanReady = true;
            }
        }
    }
}
