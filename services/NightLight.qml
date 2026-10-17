pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Native blue-light filter. The actual colour transform is applied by the
// `qsnative nightlight` daemon over Hyprland's CTM protocol; this singleton is
// the UI-facing state (on/off + colour temperature) and the socket client.
//
// Only colour temperature is exposed: a blue-light filter shifts the white
// point away from blue (Kelvin), which is the health-relevant knob. Gamma and
// screen brightness are NOT part of this feature.
//
// The filter is Hyprland's CTM protocol (`hyprland_ctm_control_manager_v1`),
// which niri does not implement: `supported` is false there, so the socket is
// never dialled (no retry/`ConnectionRefused` churn) and the qsnative daemon
// does not even start the nightlight subsystem in that session.
Singleton {
    id: root

    readonly property bool supported: !Session.isNiri

    readonly property string qsnative: Quickshell.shellDir + "/qsnative/target/release/qsnative"

    readonly property string sockPath: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR") || "/tmp";
        return runtime + "/qsnative-nightlight.sock";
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
        root.apply();
        root.persist();
    }

    function setEnabled(v) {
        root.enabled = v;
        root.apply();
        root.persist();
    }

    function setTemperature(k) {
        root.temperature = Math.round(Math.max(root.minTemp, Math.min(root.maxTemp, k)));
        if (root.enabled)
            root.apply();
        root.persist();
    }

    // Push the current state to the daemon. kelvin 0 means "off".
    function apply() {
        if (!root.supported)
            return;
        if (!sock.connected) {
            sock.connected = true;
            return;
        }
        sock.write((root.enabled ? root.temperature : 0) + "|100\n");
        sock.flush();
    }

    function persist() {
        writer.command = ["sh", "-c",
            'printf "%s %s\\n" "$1" "$2" > "$3"',
            "sh", root.enabled ? "1" : "0", String(root.temperature),
            root.stateFile];
        writer.running = true;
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
        running: root.supported && !sock.connected
        onTriggered: {
            if (!sock.connected)
                sock.connected = true;
        }
    }

    Process {
        id: writer
        command: ["true"]
        running: false
    }

    // Restore persisted state at startup, then push it once connected.
    Process {
        id: restoreProc
        command: ["sh", "-c", 'cat "$1" 2>/dev/null || true', "sh", root.stateFile]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = this.text.trim().split(/\s+/);
                if (parts.length >= 1)
                    root.enabled = parts[0] === "1";
                if (parts.length >= 2) {
                    const k = parseInt(parts[1], 10);
                    if (!isNaN(k) && k > 0)
                        root.temperature = k;
                }
                // Socket may already be connected by now; push.
                root.apply();
            }
        }
    }
}
