pragma Singleton

import QtQuick
import Quickshell

// Global corner-radius source of truth. Every rounded surface in the shell
// (bar pill, panels, rows, buttons, chips, tracks, thumbnails) takes its radius
// from here, so ONE knob shapes the whole UI consistently:
//   Radii.pill(h)  → a fully round pill of height/width h (rows, buttons, chips)
//   Radii.fixed(v) → a designed px radius (panels, cards, small chips)
// Both are multiplied by Settings.effectiveRoundness — roundness, or 0 when
// `cornersEnabled` is off (0 = sharp, 1 = as designed). Never hardcode a
// radius in a component — a component that picks its own value ignores the
// setting and looks broken next to the others. BOTH functions must read
// effectiveRoundness: a leftover `Settings.roundness` here is exactly what
// made panels/cards ignore the "rounded corners" checkbox.
Singleton {
    id: root

    function pill(size: real): real {
        return Math.max(0, size / 2 * Settings.effectiveRoundness);
    }

    function fixed(value: real): real {
        return Math.max(0, value * Settings.effectiveRoundness);
    }
}
