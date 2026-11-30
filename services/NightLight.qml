pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Native blue-light filter. The actual colour transform is applied by the
// `veyra nightlight` daemon; this singleton is the UI-facing state
// (on/off + colour temperature) and the socket client.
//
// Only colour temperature is exposed: a blue-light filter shifts the white
// point away from blue (Kelvin), which is the health-relevant knob. Gamma and
// screen brightness are NOT part of this feature.
//
// Works on both compositors: Hyprland via `hyprland_ctm_control_manager_v1`
// (3x3 CTM), niri via `zwlr_gamma_control_manager_v1` (per-output gamma LUT).
// The daemon picks whichever the compositor advertises; the QML side is
// identical, so the control center tile and panel are always available.
Singleton {
    id: root

    readonly property string veyra: Quickshell.shellDir + "/veyra/target/release/veyra"

    // SVG icon (icons/display/night-light.svg): control-center tile + panel.
    readonly property string icon: Quickshell.shellDir + "/icons/display/night-light.svg"

    // Per-shell instance dir, matching veyra's instance_dir(): every
    // quickshell process (this config or another project's) talks to ITS OWN
    // daemon only.
    readonly property string sockPath: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR") || "/tmp";
        return runtime + "/veyra-" + Quickshell.processId + "/veyra-nightlight.sock";
    }
    readonly property string stateFile: {
        const home = Quickshell.env("HOME") || "";
        return home + "/.config/quickshell/nightlight.state";
    }

    // Kelvin bounds and the default warmth.
    readonly property int minTemp: 1900
    readonly property int maxTemp: 6500
    readonly property int defaultTemp: 4000

    property bool enabled: false
    // Remembered warmth (kept even while disabled).
    property int temperature: root.defaultTemp

    // Human description of the current warmth, for the panel.
    readonly property string tempLabel: {
        const t = root.temperature;
        if (t <= 2300)
            return "candlelight";
        if (t <= 3000)
            return "cozy";
        if (t <= 3800)
            return "warm";
        if (t <= 4600)
            return "soft";
        if (t <= 5500)
            return "neutral";
        return "daylight";
    }

    function toggle() {
        root.enabled = !root.enabled;
        root.applyNow();
        root.writeState();
    }

    function setEnabled(v) {
        root.enabled = v;
        root.applyNow();
        root.writeState();
    }

    function setTemperature(k) {
        root.temperature = Math.round(Math.max(root.minTemp, Math.min(root.maxTemp, k)));
        if (root.enabled) {
            // Coalesce: a drag fires per pixel, but the daemon only needs the
            // latest value ~30x/s. One socket write per pixel stuttered the UI.
            pendingTemp = root.temperature;
            applyTimer.restart();
        }
        root.persist();
    }

    // Push the current state to the daemon. kelvin 0 means "off".
    function apply() {
        if (!sock.connected) {
            // Never dial from here: a connect before the daemon binds is a
            // ServerNotFoundError warning. `retryTimer` owns the first dial and
            // `onConnectedChanged` calls this again to push the state.
            if (Startup.daemonReady)
                sock.connected = true;
            return;
        }
        sock.write((root.enabled ? root.temperature : 0) + "|100\n");
        sock.flush();
    }

    // Immediate push (toggle / preset / switch), cancelling any pending drag
    // value so the fade target cannot be reverted by a stale write.
    function applyNow() {
        applyTimer.stop();
        pendingTemp = -1;
        root.apply();
    }

    // The state file is written by veyra (`state.put`): the file path lives
    // there, so one sh-`printf` fork per debounced slider release is gone. Save
    // once the user stops (or on a toggle, immediately).
    function persist() {
        persistTimer.restart();
    }

    function writeState() {
        Store.rpc("state.put", {
            name: "nightlight",
            text: (root.enabled ? "1" : "0") + " " + root.temperature
        });
    }

    property int pendingTemp: -1

    Timer {
        id: applyTimer
        interval: 33
        repeat: false
        onTriggered: {
            if (root.pendingTemp < 0)
                return;
            root.pendingTemp = -1;
            root.apply();
        }
    }

    Timer {
        id: persistTimer
        interval: 350
        repeat: false
        onTriggered: root.writeState()
    }

    Socket {
        id: sock
        path: root.sockPath
        connected: false

        onConnectedChanged: {
            if (connected)
                root.apply();
        }
        onError: retryTimer.restart()
    }

    // The daemon may not be listening yet when the shell starts; retry until
    // the connection sticks.
    Timer {
        id: retryTimer
        interval: 1500
        repeat: true
        running: !sock.connected && Startup.daemonReady
        onTriggered: {
            if (!sock.connected)
                sock.connected = true;
        }
    }

    // Restore persisted state at startup, then push it once connected.
    // FileView reads it in-process — the old `sh -c cat` fork was pure boot
    // cost. A missing file simply leaves the defaults; the socket's own
    // onConnectedChanged pushes them to the daemon.
    FileView {
        id: stateFileView
        path: root.stateFile
        onLoaded: {
            const parts = this.text().trim().split(/\s+/);
            if (parts.length >= 1)
                root.enabled = parts[0] === "1";
            if (parts.length >= 2) {
                const k = parseInt(parts[1], 10);
                if (!isNaN(k) && k > 0)
                    root.temperature = k;
            }
            // Socket may already be connected by now; push the restored value.
            root.apply();
        }
    }
}
