pragma Singleton

import QtQuick
import Quickshell

// Startup staging for the whole shell.
//
// The ONLY things the user needs on the first frames are the bar and the
// wallpaper. Everything else used to run unconditionally at boot (MIME index,
// launcher/notification SQLite, screencopy pre-warm, nmcli probe, backlight
// detection, every popup panel compiled from the start), which on battery —
// low clocks, no turbo — delayed the first usable frame noticeably.
//
// Rule: work that the user can trigger themselves (opening a panel, taking a
// screenshot, locking) is loaded ON DEMAND by its owner and never waits for
// these flags. These phases only cover work that is purely preparatory:
//
//   warm    (~0.8 s) the shell has almost certainly painted its first frames.
//           Small, user-visible state can load here: notification history,
//           backlight/udev detection for the OSD.
//   settled (~3 s)  expensive warm-up that would compete with the first
//           wallpaper decode and QML compile: the screencopy pre-warm.
//
// Timers only start ticking once the whole QML tree is built, so the phases
// can never fire before the shell exists. They are deliberately time-based
// instead of "first frame" based: quickshell has no portable first-frame
// signal, and moving work a few hundred ms past construction is enough for
// the compositor to show the bar. `settled` is chained AFTER `warm` rather
// than timed from construction: on battery a cold QML build can take longer
// than a fixed 3 s, and an absolute timer would then fire on the first event
// loop tick — exactly when the bar is first painted.
Singleton {
    id: root

    // First frames are on screen; light background work may start.
    property bool warm: false
    // Startup is over; heavy warm-up may start.
    property bool settled: false
    // The qsnative daemon answers on every socket. `ensure-daemon` does not
    // exit before that, so the socket clients can dial without a failed
    // connect (ServerNotFoundError warning) and without retrying.
    property bool daemonReady: false

    Timer {
        id: warmTimer
        interval: 800
        running: true
        onTriggered: {
            root.warm = true;
            settleTimer.start();
        }
    }

    Timer {
        id: settleTimer
        interval: 2200
        running: false
        onTriggered: root.settled = true
    }
}
