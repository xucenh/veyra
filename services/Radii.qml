pragma Singleton

import QtQuick
import Quickshell

// Global corner-radius source of truth. Every rounded surface in the shell
// (bar pill, panels, rows, buttons, chips, tracks, thumbnails) takes its radius
// from here, so ONE knob shapes the whole UI consistently:
//   Radii.pill(h)  → a fully round pill of height/width h (rows, buttons, chips)
//   Radii.fixed(v) → a designed px radius (panels, cards, small chips)
// Both are multiplied by Settings.roundness (0 = sharp everywhere, 1 = as
// designed). Never hardcode a radius in a component — a component that picks
// its own value ignores the setting and looks broken next to the others.
Singleton {
    id: root

    function pill(size: real): real {
        return Math.max(0, size / 2 * Settings.roundness);
    }

    function fixed(value: real): real {
        return Math.max(0, value * Settings.roundness);
    }
}
