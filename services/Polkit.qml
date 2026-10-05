pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Polkit

// PolicyKit authentication agent. Owns the single PolkitAgent (the impl allows
// only one instance) and exposes the active AuthFlow for the popup.
//
// Password stays in-process: submit() goes straight into libpolkit's PAM
// session. Never log the password, cookie, or full flow object.
Singleton {
    id: root

    readonly property bool active: agent.isActive
    readonly property var flow: agent.flow
    readonly property bool registered: agent.isRegistered

    // True when the user can type something useful (a prompt is showing).
    readonly property bool interactionAvailable: {
        const f = agent.flow;
        return agent.isActive && f !== null && f.isResponseRequired;
    }

    // Daemon messages often end with "." — strip for a cleaner title.
    readonly property string cleanMessage: {
        const f = agent.flow;
        if (!f || !f.message)
            return "";
        return f.message.endsWith(".") ? f.message.slice(0, -1) : f.message;
    }

    // Prompts come as "Password:" / "Password for user:" — trim, strip the
    // colon, fall back to a generic label.
    readonly property string cleanPrompt: {
        const f = agent.flow;
        if (!f || !f.inputPrompt)
            return f && !f.responseVisible ? "Password" : "Input";
        let p = f.inputPrompt.trim();
        if (p.endsWith(":"))
            p = p.slice(0, -1).trim();
        return p === "" ? (f.responseVisible ? "Input" : "Password") : p;
    }

    readonly property var identities: {
        const f = agent.flow;
        return f ? f.identities : [];
    }

    function submit(password: string) {
        const f = agent.flow;
        if (f)
            f.submit(password);
    }

    function cancel() {
        const f = agent.flow;
        if (f)
            f.cancelAuthenticationRequest();
    }

    function selectIdentity(identity) {
        const f = agent.flow;
        if (f)
            f.selectedIdentity = identity;
    }

    PolkitAgent {
        id: agent
    }
}
