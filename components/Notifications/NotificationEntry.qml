import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import qs.services

// One notification record. Caches the fields we render off the live
// Notification object (its properties churn) and owns the toast lifetime: a
// strict 5s countdown for Low/Normal that pauses while hovered and resumes from
// the remaining time, and no countdown for Critical (never auto-expires).
QtObject {
    id: root

    property Notification notification: null
    property bool restored: false
    // Unique key for ScriptModel (keeps toast delegates stable across queue
    // changes so the slide animations work instead of recreating everything).
    property int uid: 0

    property string nid: ""
    property string app: ""
    property string appIcon: ""
    property string summary: ""
    property string body: ""
    property string image: ""
    property string desktop: ""
    // Cached { identifier, text } copies for rendering + persistence.
    property var actions: []

    // Live action handles, used to actually invoke. Empty for restored rows
    // (their server-side object is long gone).
    property var actionObjects: []

    // Actions with no label render as an empty pill: drop them (the
    // identifier-only "default" action is invoked by clicking the card).
    readonly property var shownActions: root.actions.filter(
        a => a && a.text && String(a.text).trim() !== "")

    // Client progress (0..100) from the "value"/"progress" hints, or -1.
    property int progress: -1
    property bool hasInlineReply: false
    property string inlineReplyPlaceholder: "Reply"

    // Measured card height, reported by the toast card so the host can lay the
    // column out (positions + window height) from one source of truth.
    property real cardHeight: 96

    property int urgency: NotificationUrgency.Normal
    property bool resident: false
    property bool isTransient: false
    property bool closed: false
    // Set while Notifications.remove() is tearing this record down, so a second
    // click can never queue a duplicate destroy.
    property bool removing: false
    property bool seen: false
    property double time: Date.now()

    // Toast lifecycle: "waiting" (queued) | "visible" | "hiding" | "gone"
    property string toastState: restored ? "gone" : "waiting"
    property bool hovered: false

    readonly property bool isCritical: urgency === NotificationUrgency.Critical
    readonly property bool live: root.notification !== null
    readonly property string timeText: Qt.formatDateTime(new Date(root.time), "HH:mm")
    readonly property string relTime: {
        const diff = Date.now() - root.time;
        const m = Math.floor(diff / 60000);
        if (m < 1) return "now";
        if (m < 60) return m + "m";
        const h = Math.floor(m / 60);
        if (h < 24) return h + "h";
        return Qt.formatDateTime(new Date(root.time), "dd MMM");
    }

    // ── Toast duration ──
    // The sender's `expireTimeout` wins when it sets one (freedesktop spec:
    // -1 = server default, 0 = never expire). Critical and resident records
    // always stay until the user dismisses them. `timeout` is the duration of
    // the CURRENT showing, assigned in beginCountdown().
    readonly property int defaultTimeout: 5000
    readonly property int appTimeout: {
        if (!notification)
            return -1;
        // Quickshell exposes the freedesktop expire_timeout in SECONDS.
        const t = Number(notification.expireTimeout);
        return isFinite(t) ? Math.round(t * 1000) : -1;
    }

    function effectiveTimeout(): int {
        if (root.isCritical || root.resident || root.appTimeout === 0)
            return 0;
        return root.appTimeout > 0 ? root.appTimeout : root.defaultTimeout;
    }

    property int timeout: defaultTimeout
    property real remaining: timeout
    property real startedAt: 0
    property real elapsed: 0
    property bool counting: false

    readonly property real progressFraction: {
        if (root.isCritical || root.resident || root.timeout <= 0)
            return 1;
        const left = root.remaining - root.elapsed;
        return Math.max(0, Math.min(1, left / root.timeout));
    }

    readonly property Connections conn: Connections {
        target: root.notification
        function onClosed(reason): void {
            root.closed = true;
            root.counting = false;
            // The server destroys the Notification right after this signal
            // returns, so drop our reference now: any later use (a re-sent id,
            // an action click, a stray binding) must not touch freed memory.
            root.notification = null;
            root.actionObjects = [];
            Notifications.close(root, reason);
        }
        function onSummaryChanged(): void { root.syncFields(); }
        function onBodyChanged(): void { root.syncFields(); }
        function onAppIconChanged(): void { root.syncFields(); }
        function onAppNameChanged(): void { root.syncFields(); }
        function onImageChanged(): void { root.syncFields(); }
        function onDesktopEntryChanged(): void { root.syncFields(); }
        function onUrgencyChanged(): void { root.syncFields(); }
        function onActionsChanged(): void { root.syncFields(); }
    }

    readonly property Timer timer: Timer {
        interval: 50
        repeat: true
        running: root.counting
        onTriggered: {
            root.elapsed = Date.now() - root.startedAt;
            if (root.elapsed >= root.remaining) {
                root.counting = false;
                Notifications.toastExpired(root);
            }
        }
    }

    // Removes the toast from the model once its hide animation has played.
    readonly property Timer hideTimer: Timer {
        interval: Settings.animationsEnabled ? 320 : 0
        running: root.toastState === "hiding"
        onTriggered: Notifications.finishHide(root)
    }

    Component.onCompleted: syncFields()

    function syncFields(): void {
        if (!notification)
            return;
        nid = String(notification.id === undefined || notification.id === null ? "" : notification.id);
        app = notification.appName || "";
        appIcon = notification.appIcon || "";
        summary = notification.summary || "";
        body = notification.body || "";
        image = notification.image || "";
        desktop = notification.desktopEntry || "";
        urgency = notification.urgency;
        resident = notification.resident;
        isTransient = notification["transient"] || false;
        hasInlineReply = notification.hasInlineReply;
        inlineReplyPlaceholder = notification.inlineReplyPlaceholder || "Reply";
        actionObjects = notification.actions.slice();
        actions = notification.actions.map(a => ({ identifier: a.identifier, text: a.text }));

        progress = -1;
        const hints = notification.hints || {};
        if (typeof hints.value === "number")
            progress = Math.max(0, Math.min(100, Math.round(hints.value)));
        else if (typeof hints.progress === "number")
            progress = Math.max(0, Math.min(100, Math.round(hints.progress)));

        Notifications.persist(root);
    }

    function beginCountdown(): void {
        // 0 means "never auto-hide": sticky toast (Critical, resident, or the
        // app asked for an infinite timeout).
        root.timeout = root.effectiveTimeout();
        root.remaining = root.timeout;
        root.elapsed = 0;
        root.startedAt = Date.now();
        root.counting = root.timeout > 0;
    }

    function pauseCountdown(): void {
        if (!root.counting)
            return;
        root.remaining = Math.max(0, root.remaining - (Date.now() - root.startedAt));
        root.elapsed = 0;
        root.counting = false;
    }

    function resumeCountdown(): void {
        if (root.counting || root.remaining <= 0 || root.closed)
            return;
        root.startedAt = Date.now();
        root.elapsed = 0;
        root.counting = true;
    }

    function appIconSource(): string {
        return appIcon === "" ? "" : Quickshell.iconPath(appIcon, true);
    }

    // The notification image can be a real file path, a file:/ URL, or a
    // provider URL like `image://qsimage/N`. Only try icon lookup for bare
    // names; otherwise pass it through verbatim (the old code ran provider URLs
    // through iconPath, which resolved to nothing -> the blank rectangle).
    function imageSource(): string {
        if (image === "")
            return "";
        if (image.indexOf("://") !== -1 || image.startsWith("/"))
            return image;
        return Quickshell.iconPath(image, true);
    }

    // Click: prefer the app's own "default" action (usually raises its window),
    // else a window matching the app class, else launch the desktop entry.
    function open(): void {
        if (!live) {
            focusApp();
            return;
        }
        const def = actionObjects.find(a => a.identifier === "default");
        if (def) {
            try { def.invoke(); } catch (e) {}
            if (!resident)
                Notifications.remove(root);
            return;
        }
        focusApp();
        if (!resident)
            Notifications.remove(root);
    }

    function focusApp(): void {
        let entry = null;
        if (desktop !== "")
            entry = DesktopEntries.byId(desktop);
        if (!entry && app !== "")
            entry = DesktopEntries.heuristicLookup(app);

        const candidates = [];
        if (entry && entry.startupClass)
            candidates.push(String(entry.startupClass).toLowerCase());
        if (entry && entry.name)
            candidates.push(String(entry.name).toLowerCase());
        if (desktop !== "")
            candidates.push(desktop.toLowerCase());
        if (app !== "")
            candidates.push(app.toLowerCase());

        // Raise an existing window of this app through the session backend
        // (Hyprland WM class match / niri appId match); apps with no window
        // open fall through to launching their command.
        if (Session.ops && Session.ops.focusByNames(candidates))
            return;

        if (entry && entry.command)
            Quickshell.execDetached(entry.command);
    }

    function invokeAction(identifier): void {
        if (!live)
            return;
        const action = actionObjects.find(a => a.identifier === identifier);
        const isResident = resident;
        if (action) {
            try { action.invoke(); } catch (e) {}
        }
        if (!isResident)
            Notifications.remove(root);
    }

    function sendReply(text): void {
        if (!live || !hasInlineReply || text === "")
            return;
        try { notification.sendInlineReply(text); } catch (e) {}
        Notifications.remove(root);
    }
}