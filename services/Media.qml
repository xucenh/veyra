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
    readonly property real position: root.active ? root.active.position : 0

    function toggle() {
        if (root.active && root.active.canTogglePlaying)
            root.active.togglePlaying();
    }

    function stop() {
        if (root.active)
            root.active.stop();
    }

    function seekTo(v) {
        const p = root.active;
        if (p && p.canSeek && p.positionSupported)
            p.position = v;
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

    FrameAnimation {
        running: root.isPlaying
        onTriggered: root.active.positionChanged()
    }
}
