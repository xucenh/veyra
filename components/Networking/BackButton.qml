import QtQuick
import Quickshell
import qs.services

// Shared "back" control for every drilled-in popup page (network, bluetooth,
// mullvad, tray menu, agents). The Nerd Font back glyph sat visibly off-centre
// inside IconButton's round hover target on all of them: its ink is not
// symmetric in the glyph cell. This draws a geometry-centred chevron from
// icons/ui/back.svg instead, so the hover ring and the arrow share one centre
// and every panel uses the exact same button.
IconButton {
    // Mirrors the same chevron for "next" controls (calendar month paging).
    // The hover target is a circle, so rotating the whole button is visually a
    // flipped chevron without moving the hit area.
    property bool forward: false

    iconSource: Quickshell.shellDir + "/icons/ui/back.svg"
    rotation: forward ? 180 : 0
}
