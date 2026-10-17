pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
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

    // Keyboard layout chip: the compositor-agnostic raw layout name comes from
    // Session.ops (hyprclt on Hyprland, the Niri plugin's KeyboardLayouts on
    // niri), mapped here — the lock chip shows Persian as "fa", the bar chip
    // (services/KeyboardLayout.qml) as "pr".
    readonly property string kbLayout: {
        const name = String(Session.keyboardLayoutName || "").toLowerCase();
        if (name.indexOf("persian") >= 0 || name.indexOf("farsi") >= 0 || name.indexOf("iran") >= 0 || name.indexOf("fa") === 0)
            return "fa";
        if (name.indexOf("english") >= 0 || name.indexOf("us") === 0)
            return "en";
        return name === "" ? "en" : name.substring(0, 2);
    }
}
