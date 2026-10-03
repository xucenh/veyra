pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Screenshot tool, backed by `grim` + `magick`, clipboard via `wl-copy`.
// Saves timestamped PNGs under ~/Pictures/Screenshots.
//
// Three modes, driven by the `screenshot` IPC target:
//   full    - every output composited into one image (grim handles this)
//   monitor - the focused monitor only
//   area    - FREEZE the screen first: grim grabs the whole desktop to a temp
//             file, the region-select overlays then display that frozen frame
//             so nothing on screen moves while you drag. The selection is cut
//             out of the frozen file with `magick -crop` (not re-grabbed), so
//             the overlay mapping/unmapping can never bleed into the result.
//
// All dynamic values (geometry, dir, name, paths) are passed as positional
// ARGUMENTS to `sh -c`, never interpolated, so nothing the user draws can
// inject shell.
Singleton {
    id: root

    // Region-select overlays observe this; true once the freeze is captured
    // and the user may drag. Never true while the freeze is still running.
    property bool regionActive: false

    // Temp file holding the frozen full-desktop frame (composite of all outputs).
    property string freezePath: ""
    // Bumped every freeze so the constant-named file reloads in the overlays
    // (an unchanged Image.source string would keep the previous frame cached).
    property int freezeRevision: 0

    readonly property string freezeUrl: root.freezePath !== ""
        ? "file://" + root.freezePath + "?v=" + root.freezeRevision
        : ""

    readonly property string saveDir: (Quickshell.env("HOME") || "") + "/Pictures/Screenshots"

    // grim flags for the current non-area capture (empty for `full`).
    property var extraArgs: []

    function freezeTarget() {
        return Quickshell.cachePath("screenshot-freeze.png");
    }

    function timestamp() {
        const d = new Date();
        const p = n => String(n).padStart(2, "0");
        return "Screenshot_" + d.getFullYear() + "-" + p(d.getMonth() + 1) + "-" + p(d.getDate())
            + "_" + p(d.getHours()) + "-" + p(d.getMinutes()) + "-" + p(d.getSeconds()) + ".png";
    }

    // full / monitor: grim straight to the destination (no overlay involved).
    function capture() {
        if (captureProc.running)
            return;
        const name = root.timestamp();
        // dir/name come first ($1/$2) so the rest of argv can be grim's own
        // flags after `shift 2`. grim is hardcoded in the script.
        captureProc.command = [
            "sh", "-c",
            'd="$1"; n="$2"; shift 2; mkdir -p "$d"; grim "$@" "$d/$n" && wl-copy -t image/png < "$d/$n" >/dev/null 2>&1',
            "sh", root.saveDir, name
        ].concat(root.extraArgs);
        captureProc.running = true;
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

    // Freeze the desktop, THEN show the selection overlays. If a freeze is
    // already in flight the request is ignored.
    function area(): void {
        if (root.regionActive || freezeProc.running)
            return;
        root.regionActive = false;
        root.freezePath = root.freezeTarget();
        freezeProc.command = ["grim", "-t", "png", root.freezePath];
        freezeProc.running = true;
    }

    // Called by a RegionSelect overlay on release. x/y/w/h are in GLOBAL
    // (desktop) coordinates; the frozen image origin matches grim's, so the
    // crop is exact for a single-monitor layout.
    function confirmArea(x: int, y: int, w: int, h: int): void {
        if (!root.regionActive)
            return;
        root.regionActive = false;
        if (w <= 0 || h <= 0 || root.freezePath === "") {
            root.freezePath = "";
            return;
        }
        cropArea(x, y, w, h);
    }

    function cancelArea(): void {
        root.regionActive = false;
        root.freezePath = "";
    }

    // Cut the selection out of the frozen frame and save+copy it.
    function cropArea(x, y, w, h) {
        if (captureProc.running || root.freezePath === "")
            return;
        const name = root.timestamp();
        const geom = w + "x" + h + "+" + x + "+" + y;
        captureProc.command = [
            "sh", "-c",
            'd="$1"; n="$2"; s="$3"; g="$4"; mkdir -p "$d"; magick "$s" -crop "$g" +repage "$d/$n" && wl-copy -t image/png < "$d/$n" >/dev/null 2>&1',
            "sh", root.saveDir, name, root.freezePath, geom
        ];
        captureProc.running = true;
        root.freezePath = "";
    }

    Process {
        id: freezeProc
        onExited: (code) => {
            if (code === 0) {
                // Bump now, not before the grab: the overlays must load the
                // completed file, and the URL change also forces a reload.
                root.freezeRevision++;
                root.regionActive = true;
            } else {
                root.freezePath = "";
            }
        }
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
