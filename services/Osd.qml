pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.services

// Backing state for the on-screen display. This singleton is purely a
// listener: it watches the default audio sink/source (Pipewire) and the
// backlight sysfs file (udev), and emits `shown` whenever one of them changes.
// It does not own any keybinds or IPC — volume/brightness are driven by
// wpctl/brightnessctl from the Hyprland config, and we observe the result.
Singleton {
    id: root

    // "volume" | "mic" | "brightness" | "" (empty = nothing shown yet)
    property string type: ""
    property real value: 0      // 0..1
    property bool muted: false

    signal shown()
    signal hidden()

    readonly property string icon: {
        if (root.type === "brightness")
            return "\udb80\udce0";               // md-brightness-6
        if (root.type === "mic")
            return root.muted ? "\udb80\udf6d"   // md-microphone-off
                              : "\udb80\udf6c";  // md-microphone
        // volume
        if (root.muted || root.value <= 0)
            return "\udb81\udf5f";               // md-volume-mute
        if (root.value < 0.33)
            return "\udb81\udd7f";               // md-volume-low
        if (root.value < 0.66)
            return "\udb81\udd80";               // md-volume-medium
        return "\udb81\udd7e";                   // md-volume-high
    }

    Timer {
        id: hideTimer
        interval: 2500
        onTriggered: root.hide()
    }

    // Whether the OSD is currently meant to be on screen. The bar keeps its
    // popup open while true and closes it on `hidden`.
    property bool visible: false

    function show(kind, level, isMuted) {
        // Ignore anything during the first moment after the shell starts: the
        // initial Pipewire/sysfs sync and any spurious boot uevent would
        // otherwise pop an OSD although the user changed nothing.
        if (!root.startupDone)
            return;
        root.type = kind;
        root.value = Math.max(0, Math.min(1, level));
        root.muted = isMuted;
        root.visible = true;
        root.shown();
        hideTimer.restart();
    }

    function hide() {
        root.visible = false;
        root.hidden();
    }

    // Suppresses `show()` until the initial sync has settled.
    property bool startupDone: false

    Timer {
        interval: 1200
        running: true
        onTriggered: root.startupDone = true
    }

    // ── Audio (volume + microphone) ──────────────────────────────────────
    // PwObjectTracker keeps the default sink/source bound; PwNodeAudio
    // volume/muted are only valid while bound. Listeners re-target on every
    // default-device swap (sinkNode/sourceNode change) and the first event
    // after a rebind is the sync, not a user change, so it is skipped.
    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource]
    }

    readonly property var sinkNode: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null
    readonly property var sourceNode: Pipewire.defaultAudioSource ? Pipewire.defaultAudioSource.audio : null

    // Ignore events that arrive right after a (re)bind: the initial sync.
    property bool syncSettling: true
    Timer {
        id: syncTimer
        interval: 800
        onTriggered: root.syncSettling = false
    }
    function rebindSettle() {
        root.syncSettling = true;
        syncTimer.restart();
    }
    // Device swap: re-arm the sync skip, and show the new device level
    // (DMS VolumeOSD: onAudioSinkChanged -> show).
    onSinkNodeChanged: {
        rebindSettle();
        if (sinkNode)
            show("volume", sinkNode.volume, sinkNode.muted);
    }
    onSourceNodeChanged: rebindSettle()

    Connections {
        target: root.sinkNode
        ignoreUnknownSignals: true

        function onVolumeChanged() {
            if (!root.syncSettling)
                root.show("volume", root.sinkNode.volume, root.sinkNode.muted);
        }

        function onMutedChanged() {
            if (!root.syncSettling)
                root.show("volume", root.sinkNode.volume, root.sinkNode.muted);
        }
    }

    Connections {
        target: root.sourceNode
        ignoreUnknownSignals: true

        function onVolumeChanged() {
            if (!root.syncSettling)
                root.show("mic", root.sourceNode.volume, root.sourceNode.muted);
        }

        function onMutedChanged() {
            if (!root.syncSettling)
                root.show("mic", root.sourceNode.volume, root.sourceNode.muted);
        }
    }

    // ── Brightness (event based) ─────────────────────────────────────────
    // Brightness has no Pipewire-like API; read the sysfs backlight value and
    // reload it on kernel uevents so `brightnessctl` changes are observed.
    // Detection (two forks: `sh` + `udevadm monitor`) waits for Startup.warm,
    // i.e. after the first frames. The bar/volume OSD do not depend on it and
    // the `show()` guard above already ignores the initial sync.
    property real brightness: 0
    property int maxBrightness: 0
    property string backlightDevice: ""
    property bool brightnessReady: false

    Process {
        id: backlightDetect
        command: ["sh", "-c", "ls -1 /sys/class/backlight 2>/dev/null | head -n 1"]
        running: Startup.warm
        stdout: StdioCollector {
            onStreamFinished: {
                const dev = text.trim();
                if (dev.length > 0)
                    root.backlightDevice = dev;
            }
        }
    }

    FileView {
        id: maxBrightnessFile
        path: root.backlightDevice !== ""
            ? "/sys/class/backlight/" + root.backlightDevice + "/max_brightness" : ""
        onLoaded: {
            const val = parseInt(text().trim());
            if (!isNaN(val) && val > 0) {
                root.maxBrightness = val;
                if (brightnessFile.path !== "")
                    brightnessFile.reload();
            }
        }
    }

    FileView {
        id: brightnessFile
        path: root.backlightDevice !== ""
            ? "/sys/class/backlight/" + root.backlightDevice + "/brightness" : ""
        onLoaded: {
            // Ignore reads until max_brightness is known, else the first read is
            // scaled against the default max and the next (correct) read looks
            // like a real change -> a spurious OSD at startup.
            if (root.maxBrightness <= 0)
                return;
            const val = parseInt(text().trim());
            if (isNaN(val))
                return;
            const level = Math.max(0, Math.min(1, val / root.maxBrightness));
            const first = !root.brightnessReady;
            root.brightnessReady = true;
            if (first) {
                root.brightness = level;
                return;
            }
            if (Math.abs(root.brightness - level) > 0.001) {
                root.brightness = level;
                root.show("brightness", level, false);
            }
        }
    }

    Process {
        id: udevMonitor
        command: ["udevadm", "monitor", "--kernel", "--subsystem-match=backlight"]
        running: Startup.warm && root.backlightDevice !== ""
        stdout: SplitParser {
            onRead: data => {
                if (data.includes("change"))
                    brightnessFile.reload();
            }
        }
    }
}
