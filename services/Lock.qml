pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Services.Pam

// Session lock state + PAM auth. Surfaces (`components/Lock/LockSurface.qml`)
// are per-screen but all auth lives here, so every monitor shares one attempt.
// Unlock happens ONLY on `PamResult.Success` — there is no IPC unlock.
// Password text stays in-process (straight into `pam.respond`), never logged.
Singleton {
    id: root

    property bool locked: false
    property string errorLine: ""
    property string kbLayout: "en"
    property int failCount: 0

    property string pendingText: ""

    // Emitted right BEFORE `locked` flips false, while the lock surfaces are
    // still mapped: they park focus on a plain item so Qt's Wayland plugin
    // releases the text-input surface while it is still alive (see
    // LockSurface / the "Wayland text-input focus" section in AGENTS.md). A
    // plain `Connections onLocked` would race quickshell's surface teardown.
    signal preUnlock()

    IpcHandler {
        target: "lock"
        function lock(): void {
            root.requestLock();
        }
        function isLocked(): bool {
            return root.locked;
        }
    }

    PamContext {
        id: pam

        onResponseRequiredChanged: {
            if (pam.responseRequired)
                root.flush();
        }
        onCompleted: result => {
            root.pendingText = "";
            if (result === PamResult.Success) {
                root.errorLine = "";
                root.preUnlock();
                root.locked = false;
            } else if (result === PamResult.Failed) {
                root.errorLine = "incorrect password, try again";
                root.failCount++;
                pam.start();
            } else if (result === PamResult.MaxTries) {
                root.errorLine = "too many attempts — wait, then press Enter";
            } else {
                root.errorLine = "authentication error — press Enter to retry";
            }
        }
        onError: {
            root.errorLine = "authentication error — press Enter to retry";
        }
    }

    function requestLock(): void {
        if (root.locked)
            return;
        root.errorLine = "";
        root.pendingText = "";
        root.refreshLayout();
        root.locked = true;
        if (!pam.active && !pam.start())
            root.errorLine = "authentication error — press Enter to retry";
    }

    // Called by the surface on Enter. Holds the text until PAM asks for it,
    // then answers exactly once. The surface clears its own field via failCount.
    function submit(text: string): void {
        if (!root.locked)
            return;
        root.pendingText = text;
        if (!pam.active) {
            if (!pam.start())
                root.errorLine = "authentication error — press Enter to retry";
        } else {
            root.flush();
        }
    }

    function flush(): void {
        if (root.pendingText !== "" && pam.active && pam.responseRequired) {
            const answer = root.pendingText;
            root.pendingText = "";
            pam.respond(answer);
        }
    }

    // Idle auto-lock (10 min, honours inhibitors e.g. fullscreen video).
    IdleMonitor {
        timeout: 600
        respectInhibitors: true
        onIsIdleChanged: {
            if (isIdle)
                root.requestLock();
        }
    }

    // Keyboard layout chip: poll the main keyboard on lock + on every Hyprland
    // layout switch while locked. Maps the active keymap to a short code.
    Process {
        id: kbProc
        command: ["hyprctl", "devices", "-j"]
        stdout: StdioCollector {
            onStreamFinished: root.applyLayout(this.text)
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (root.locked && event.name === "activelayout" && !kbProc.running)
                kbProc.running = true;
        }
    }

    function refreshLayout(): void {
        if (!kbProc.running)
            kbProc.running = true;
    }

    function applyLayout(json: string): void {
        try {
            const devs = JSON.parse(json).keyboards || [];
            let kb = null;
            for (const k of devs) {
                if (k.main) {
                    kb = k;
                    break;
                }
            }
            if (!kb && devs.length > 0)
                kb = devs[0];
            if (!kb)
                return;
            const name = String(kb.active_keymap || kb.layout || "en").toLowerCase();
            if (name.indexOf("english") >= 0 || name.indexOf("us") === 0)
                root.kbLayout = "en";
            else if (name.indexOf("persian") >= 0 || name.indexOf("farsi") >= 0 || name.indexOf("iran") >= 0 || name.indexOf("fa") === 0)
                root.kbLayout = "fa";
            else
                root.kbLayout = name.substring(0, 2);
        } catch (e) {
        }
    }
}
