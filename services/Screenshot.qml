pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Screenshot tool: captures with `grim`, saves a timestamped PNG under
// ~/Pictures/Screenshots and pipes the same file into the Wayland clipboard
// via `wl-copy -t image/png`.
//
// Three modes, driven by the `screenshot` IPC target:
//   full    - every output composited into one image (grim handles this)
//   monitor - the focused monitor only
//   area    - arms the Quickshell region-select overlays; the actual capture
//             runs only after the user confirms a rectangle
//
// The capture is a `sh -c` wrapper because we need to mkdir + grim + wl-copy.
// Every dynamic value (geometry, dir, name) is passed as a positional ARGUMENT,
// never interpolated into the script, so nothing the user draws can inject shell.
Singleton {
    id: root

    // Region-select overlays observe this; true while the user is dragging.
    property bool regionActive: false

    // Geometry of a confirmed selection, staged until the overlays have
    // unmounted (otherwise grim would capture the dimmed selection UI itself).
    property string pendingGeometry: ""

    readonly property string saveDir: (Quickshell.env("HOME") || "") + "/Pictures/Screenshots"

    // grim's -g accepts "<x>,<y> <w>x<h>" directly.
    function grimArgs() {
        const args = root.extraArgs.slice();
        if (root.pendingGeometry !== "")
            args.push("-g", root.pendingGeometry);
        return args;
    }

    function timestamp() {
        const d = new Date();
        const p = n => String(n).padStart(2, "0");
        return "Screenshot_" + d.getFullYear() + "-" + p(d.getMonth() + 1) + "-" + p(d.getDate())
            + "_" + p(d.getHours()) + "-" + p(d.getMinutes()) + "-" + p(d.getSeconds()) + ".png";
    }

    // grim flags for the current capture, minus the geometry (handled above).
    property var extraArgs: []

    function capture() {
        if (captureProc.running)
            return;
        const name = root.timestamp();
        // dir/name come first ($1/$2) so the rest of argv can be grim's own
        // flags+geometry after `shift 2`. Every value is a positional argument
        // (never interpolated) so nothing the user draws can inject shell.
        captureProc.command = [
            "sh", "-c",
            'd="$1"; n="$2"; shift 2; mkdir -p "$d"; grim "$@" "$d/$n" && wl-copy -t image/png < "$d/$n" >/dev/null 2>&1',
            "sh", root.saveDir, name
        ].concat(root.grimArgs());
        captureProc.running = true;
        root.pendingGeometry = "";
        root.extraArgs = [];
    }

    function full(): void {
        root.extraArgs = [];
        root.capture();
    }

    function monitor(): void {
        const mon = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "";
        root.extraArgs = mon ? ["-o", mon] : [];
        root.capture();
    }

    function area(): void {
        root.regionActive = true;
    }

    // Called by a RegionSelect overlay on release. x/y/w/h are in GLOBAL
    // (compositor) coordinates; grim assumes a single output layout so this
    // works for the common single-monitor case.
    function confirmArea(x: int, y: int, w: int, h: int): void {
        if (!root.regionActive)
            return;
        root.regionActive = false;
        if (w <= 0 || h <= 0)
            return;
        root.pendingGeometry = x + "," + y + " " + w + "x" + h;
        // Let the overlay surfaces unmap before grim grabs the frame.
        confirmTimer.restart();
    }

    function cancelArea(): void {
        root.regionActive = false;
        root.pendingGeometry = "";
    }

    Timer {
        id: confirmTimer
        interval: 120
        onTriggered: root.capture()
    }

    Process {
        id: captureProc
    }

    IpcHandler {
        target: "screenshot"
        function full(): void { root.full(); }
        function monitor(): void { root.monitor(); }
        function area(): void { root.area(); }
    }
}
