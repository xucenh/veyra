import QtQuick
import qs.services

// On-screen display for volume / microphone / brightness changes. Slides down
// from the bar center (anchorItem null) like the launcher panel.
//
// Not interactive: no focus grab (it must never steal typing focus or be
// dismissed by a stray click) and the window mask is limited to the panel.
//
// The visuals live in OsdContent, shared with the dynamic island
// (IslandSurface.qml), which draws the same row in the bar's own surface —
// switched to the Overlay layer while the OSD is up — instead of this one.
PopupBase {
    id: root

    focusGrab: false

    contentWidth: 220
    contentHeight: 44
    // Complete pill: fully round on both ends.
    radius: Radii.pill(contentHeight)
    contentColor: Colors.surface_container

    OsdContent {
        anchors.fill: parent
        barHeight: root.barHeight
    }
}
