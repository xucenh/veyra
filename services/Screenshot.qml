pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Screenshot tool, backed by `grim` + `magick`, clipboard via `wl-copy`.
// Saves timestamped PNGs under ~/Pictures/Screenshots.
//
// Three modes, driven by the `screenshot` IPC target:
//   full    - every output composited into one image (grim handles this)
//   monitor - the focused monitor only
//   area    - FREEZE the screen first: every output is grabbed to its own temp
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

    // Per-monitor freezes: [{name, file, logicalW, pxW, pxH, scale}] in
    // Quickshell.screens order.
    // grim composites the whole desktop into ONE image normalized so the
    // bounding-box origin is (0,0) — global Hyprland coords are lost (a monitor
    // at 0x900 lands at file 0,0). Capturing each output separately with
    // `grim -o NAME` keeps every slice in its own native coordinates, so no
    // global<->file mapping is ever needed. Each overlay shows + crops only
    // its own monitor's file, using LOCAL coordinates throughout.
    //
    // `scale` (logical overlay px -> file px) is MEASURED from the grabbed
    // file, never assumed: screen.devicePixelRatio is Qt's ROUNDED scale (a
    // niri 1.2 output reports 2), and grim's frame size on fractional-scale
    // outputs is not even stable across grabs (1920x1080 / 1920x1079 /
    // 1600x900 for the same 1.2 output). The file's own size divided by the
    // overlay's logical size is the only exact mapping.
    property var freezeMonitors: []
    // Bumped every freeze so constant-named files reload in the overlays
    // (an unchanged Image.source string would keep the previous frame cached).
    property int freezeRevision: 0

    function freezeBase() {
        return Quickshell.cachePath("screenshot-freeze");
    }

    function freezeUrlFor(screenName: string): string {
        for (const m of root.freezeMonitors)
            if (m.name === screenName)
                return "file://" + m.file + "?v=" + root.freezeRevision;
        return "";
    }

    function freezeEntry(screenName: string): var {
        for (const m of root.freezeMonitors)
            if (m.name === screenName)
                return m;
        return null;
    }

    // Output name for a screen, via the session backend (Hyprland monitor
    // wrapper / niri output name).
    function monitorName(screen: var): string {
        return Session.ops ? Session.ops.outputNameFor(screen) : (screen ? String(screen.name) : "");
    }

    readonly property string saveDir: (Quickshell.env("HOME") || "") + "/Pictures/Screenshots"

    // grim flags for the current non-area capture (empty for `full`).
    property var extraArgs: []

    function freezeTarget() {
        return root.freezeBase() + ".png";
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
        const mon = Session.focusedOutputName;
        root.extraArgs = mon ? ["-o", mon] : [];
        root.capture();
    }

    // Freeze queue: one `grim -o NAME` per monitor, run SEQUENTIALLY through
    // a single Process (assigning running=true while busy silently drops).
    property var freezeQueue: []
    property int freezeFailed: 0

    // Freeze every active monitor independently, THEN show the selection
    // overlays. If a freeze is already in flight the request is ignored.
    function area(): void {
        if (root.regionActive || freezeProc.running)
            return;
        root.regionActive = false;
        root.freezeMonitors = [];
        const entries = [];
        for (const scr of Quickshell.screens) {
            const name = root.monitorName(scr);
            if (name === "")
                continue;
            entries.push({
                name: name,
                file: root.freezeBase() + "-" + name + ".png",
                // Logical size of this screen's overlay; the measured file
                // size is divided by this to get the crop factor.
                logicalW: Math.max(1, scr.width),
                pxW: 0,
                pxH: 0,
                scale: 1
            });
        }
        if (entries.length === 0)
            return;
        root.freezeMonitors = entries;
        root.freezeQueue = entries.slice();
        root.freezeFailed = 0;
        root.pumpFreeze();
    }

    function pumpFreeze() {
        if (root.freezeQueue.length === 0) {
            if (root.freezeFailed === 0) {
                // Bump now, not before the grab: the overlays must load
                // completed files, and the URL change forces a reload.
                root.freezeRevision++;
                root.regionActive = true;
            } else {
                root.freezeMonitors = [];
            }
            return;
        }
        const e = root.freezeQueue[0];
        // Print the frame's REAL pixel size after a successful grab: that is
        // the only reliable logical->file mapping (see freezeMonitors). No
        // output at all means grim failed, so the exit code is not needed.
        freezeProc.command = [
            "sh", "-c",
            'mkdir -p "$(dirname "$1")"; grim -t png -o "$2" "$1" && magick identify -format "%w %h" "$1"',
            "sh", e.file, e.name
        ];
        freezeProc.running = true;
    }

    // Driven by the grab's stdout finishing (the collector's text is only
    // complete then), never by onExited, which can fire before the read.
    function freezeFinish(text: string): void {
        const e = root.freezeQueue.length > 0 ? root.freezeQueue[0] : null;
        const parts = String(text).trim().split(/\s+/);
        const pxW = parseInt(parts[0]);
        const pxH = parseInt(parts[1]);
        if (e && pxW > 0 && pxH > 0) {
            e.pxW = pxW;
            e.pxH = pxH;
            e.scale = pxW / e.logicalW;
        } else {
            root.freezeFailed++;
        }
        root.freezeQueue = root.freezeQueue.slice(1);
        root.pumpFreeze();
    }

    // Called by a RegionSelect overlay on release. x/y/w/h are LOCAL LOGICAL
    // pixels of that overlay's monitor; the crop converts them with the
    // measured file scale (see freezeMonitors).
    function confirmArea(screenName: string, x: int, y: int, w: int, h: int): void {
        if (!root.regionActive)
            return;
        root.regionActive = false;
        const entry = root.freezeEntry(screenName);
        if (w <= 0 || h <= 0 || !entry) {
            root.freezeMonitors = [];
            return;
        }
        cropArea(entry, x, y, w, h);
    }

    function cancelArea(): void {
        root.regionActive = false;
        root.freezeMonitors = [];
    }

    // Cut the selection out of that MONITOR's own frozen file and save+copy it.
    // Right/bottom edges are the ALREADY-multiplied far corner (not extent *
    // scale) so the last pixel column/row can never round one past the file
    // edge, and everything is clamped to the MEASURED frame: a compositor may
    // return a frame a pixel short of logical * scale (1920x1079 for a 1.2
    // output), where magick would otherwise silently shrink the crop.
    function cropArea(entry: var, x, y, w, h) {
        if (captureProc.running || !entry)
            return;
        const name = root.timestamp();
        const s = entry.scale > 0 ? entry.scale : 1;
        const mw = entry.pxW > 0 ? entry.pxW : 1e9;
        const mh = entry.pxH > 0 ? entry.pxH : 1e9;
        const x0 = Math.max(0, Math.min(Math.round(x * s), mw - 1));
        const y0 = Math.max(0, Math.min(Math.round(y * s), mh - 1));
        const x1 = Math.max(x0 + 1, Math.min(Math.round((x + w) * s), mw));
        const y1 = Math.max(y0 + 1, Math.min(Math.round((y + h) * s), mh));
        const geom = (x1 - x0) + "x" + (y1 - y0) + "+" + x0 + "+" + y0;
        captureProc.command = [
            "sh", "-c",
            'd="$1"; n="$2"; s="$3"; g="$4"; mkdir -p "$d"; magick "$s" -crop "$g" +repage "$d/$n" && wl-copy -t image/png < "$d/$n" >/dev/null 2>&1',
            "sh", root.saveDir, name, entry.file, geom
        ];
        captureProc.running = true;
        root.freezeMonitors = [];
    }

    Process {
        id: freezeProc
        // Drive the queue from the stdout stream, not onExited: the engine
        // ends the stream (with its full text) before it emits exited and
        // runningChanged, so this is the earliest point where the measurement
        // is complete. Restarting the process from here is safe because the
        // old QProcess is already gone.
        stdout: StdioCollector {
            onStreamFinished: root.freezeFinish(this.text)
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
        function cancel(): void { root.cancelArea(); }
    }
}
