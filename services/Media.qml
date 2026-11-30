pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Mpris

Singleton {
    id: root

    readonly property var active: {
        const ps = Mpris.players.values;
        for (const p of ps)
            if (p.isPlaying)
                return p;
        for (const p of ps)
            if (p.trackTitle !== "")
                return p;
        return ps.length > 0 ? ps[0] : null;
    }

    readonly property bool hasPlayer: root.active !== null
    readonly property bool hasTrack: root.active !== null && root.active.trackTitle !== ""
    readonly property bool isPlaying: root.active !== null && root.active.isPlaying

    readonly property string title: root.active ? (root.active.trackTitle || "unknown title") : ""
    readonly property string artist: root.active ? (root.active.trackArtist || "unknown artist") : ""
    readonly property string album: root.active ? (root.active.trackAlbum || "") : ""
    readonly property string artUrl: root.active ? root.active.trackArtUrl : ""

    readonly property real length: root.active ? root.active.length : 0

    // ── Transport icons (icons/media/) ───────────────────────────────
    // SVG assets, tinted by the button that shows them.
    readonly property string iconDir: Quickshell.shellDir + "/icons/media"
    readonly property string prevIcon: root.iconDir + "/prev-track.svg"
    readonly property string nextIcon: root.iconDir + "/next-track.svg"
    readonly property string pauseIcon: root.iconDir + "/pause.svg"
    readonly property string resumeIcon: root.iconDir + "/resume.svg"

    // Track identity: quickshell bumps uniqueId on every trackChanged.
    readonly property int trackKey: root.active ? root.active.uniqueId : -1
    readonly property real rawPosition: root.active ? root.active.position : 0

    // Quickshell extrapolates the OLD track's position from its last anchor
    // (positionMs = anchor + elapsed) until the async Position re-query lands,
    // so after a track flip the raw value is a ghost (often the old length).
    // During a flip we count from 0 on our own clock instead, and hand back to
    // the player once its raw value agrees with that clock, or it resets below
    // the ghost. Seeks inside a flip set the clock directly.
    // ponytail: drop the flip clock once quickshell re-queries Position
    // synchronously on trackChanged upstream.
    property bool flipping: false
    property real flipGhost: 0
    property real flipEst: 0
    property double flipLast: 0
    property double flipStart: 0
    readonly property real position: flipping ? flipEst : rawPosition

    function beginFlip() {
        flipGhost = rawPosition;
        flipEst = 0;
        flipLast = Date.now();
        flipStart = flipLast;
        flipping = true;
        flipTimer.restart();
    }

    onTrackKeyChanged: beginFlip()
    onActiveChanged: beginFlip()

    onRawPositionChanged: {
        if (flipping && rawPosition < flipGhost - 2.0)
            flipping = false;   // real reset below the ghost
    }

    // Runs only while a track flip is being bridged, and gives up after
    // FLIP_GIVE_UP: a player that never re-pushes Position (mpd-mpris can sit
    // silent for minutes) would otherwise keep this 10 Hz timer alive for the
    // rest of the session.
    readonly property int flipGiveUpMs: 3000

    Timer {
        id: flipTimer
        interval: 100
        repeat: true
        running: root.flipping
        onTriggered: {
            const now = Date.now();
            if (root.isPlaying)
                root.flipEst += (now - root.flipLast) / 1000;
            root.flipLast = now;
            if (Math.abs(root.rawPosition - root.flipEst) < 1.5
                || now - root.flipStart > root.flipGiveUpMs)
                root.flipping = false;   // player agreed, or we stopped guessing
        }
    }

    function toggle() {
        if (root.active && root.active.canTogglePlaying)
            root.active.togglePlaying();
    }

    function stop() {
        if (root.active)
            root.active.stop();
    }

    // DMS behaviour: >8s in, prev restarts the track instead of skipping back.
    function previous() {
        const p = root.active;
        if (!p) return;
        if (p.position > 8 && p.canSeek && p.positionSupported) p.position = 0.1;
        else if (p.canGoPrevious) p.previous();
    }

    function seekTo(v) {
        const p = root.active;
        if (p && p.canSeek && p.positionSupported) {
            p.position = v;
            if (root.flipping) root.flipEst = v;
        }
    }

    function cycleLoop() {
        const p = root.active;
        if (!p || !p.canControl || !p.loopSupported)
            return;
        p.loopState = p.loopState === MprisLoopState.None ? MprisLoopState.Track
            : p.loopState === MprisLoopState.Track ? MprisLoopState.Playlist
            : MprisLoopState.None;
    }

    function fmt(s) {
        if (s < 0 || s !== s)
            return "0:00";
        const m = Math.floor(s / 60);
        const sec = Math.floor(s % 60);
        return m + ":" + (sec < 10 ? "0" : "") + sec;
    }

    // Position ticker: ref-counted like DMS. Runs only while a seek bar is
    // on screen (MediaPlayerContent calls addPositionRef/removePositionRef).
    property int positionConsumers: 0
    function addPositionRef() { root.positionConsumers++; }
    function removePositionRef() { root.positionConsumers = Math.max(0, root.positionConsumers - 1); }

    Timer {
        running: root.positionConsumers > 0 && root.isPlaying
        interval: 250
        repeat: true
        onTriggered: root.active.positionChanged()
    }
}
