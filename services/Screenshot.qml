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

    // Per-monitor freezes: [{name, file, scale}] in Quickshell.screens order.
    // grim composites the whole desktop into ONE image normalized so the
    // bounding-box origin is (0,0) — global Hyprland coords are lost (a monitor
    // at 0x900 lands at file 0,0). Capturing each output separately with
    // `grim -o NAME` keeps every slice in its own native coordinates, so no
    // global<->file mapping is ever needed. Each overlay shows + crops only
    // its own monitor's file, using LOCAL coordinates throughout.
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

    function monitorName(screen: var): string {
        const mon = screen ? Hyprland.monitorFor(screen) : null;
        if (mon && mon.name)
            return mon.name;
        return screen ? screen.name : "";
    }

    function monitorScale(screen: var): real {
        const mon = screen ? Hyprland.monitorFor(screen) : null;
        if (mon && mon.scale)
            return mon.scale;
        return screen && screen.devicePixelRatio ? screen.devicePixelRatio : 1;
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
        const mon = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "";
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
                scale: root.monitorScale(scr)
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
        freezeProc.command = ["sh", "-c", 'mkdir -p "$(dirname "$1")"; grim -t png -o "$2" "$1"', "sh", e.file, e.name];
        freezeProc.running = true;
    }

    // Called by a RegionSelect overlay on release. x/y/w/h are LOCAL to that
    // overlay's monitor (device pixels = file pixels for that monitor's own
    // `grim -o` freeze), so the crop needs no coordinate translation at all.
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
    // The file is native pixels (grim -o keeps the output's buffer scale), so
    // local selection coords are pre-multiplied by the monitor scale.
    function cropArea(entry: var, x, y, w, h) {
        if (captureProc.running || !entry)
            return;
        const name = root.timestamp();
        const s = entry.scale > 0 ? entry.scale : 1;
        const geom = Math.round(w * s) + "x" + Math.round(h * s)
            + "+" + Math.round(x * s) + "+" + Math.round(y * s);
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
        onExited: (code) => {
            if (code !== 0)
                root.freezeFailed++;
            root.freezeQueue = root.freezeQueue.slice(1);
            root.pumpFreeze();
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
