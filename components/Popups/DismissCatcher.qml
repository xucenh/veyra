import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services

// niri/dwl dismissal surface for a panel that is open on ANOTHER output.
//
// niri and dwl implement no focus-grab protocol, and a layer surface only
// receives input inside its own output: the open panel's own surface catches
// clicks on its monitor (PopupBase's layer click-catcher), but a click on any
// other monitor goes to that monitor's windows and bars and the panel stayed
// up. Hyprland needs none of this — HyprlandFocusGrab clears on a click
// anywhere — so the surface is only mapped when
// `Session.layerShellDismissal` holds (the window is never visible on
// Hyprland, so it is never created at all).
//
// One per screen, mapped once and never unmapped or resized (same rule as
// PopupBase: a surface map/unmap cycle is what triggers the Qt 6.12 wayland
// crash, and resizing a layer surface reconfigures it). The first map waits
// until the catcher is first needed, so boot does not pay for the idle
// window; afterwards the mask alone decides whether it takes clicks. It sits on Overlay, i.e. ABOVE the bar (Top), so while a foreign
// panel is open the whole output is a dismiss target — including the bar,
// which must not open a second panel behind the open one.
PanelWindow {
    id: root

    // Set by the Variants in shell.qml (one instance per screen).
    required property var modelData

    screen: modelData
    // niri/dwl only. A Hyprland session drops the window before it is created
    // (never mapped, never allocated), so the grab stays the only mechanism.
    // Mapped the FIRST time it has something to catch, never unmapped (the
    // crash rule forbids cycles, not the first map). Mapped at boot it was an
    // idle fullscreen QQuickWindow + GL context for a surface that is only
    // useful while a foreign panel is open.
    property bool armed: false
    // Mapping the surface flips the window's screen state, which would
    // re-enter `capturing` if it were armed synchronously from its own change
    // handler (QML reports that as a binding loop). Arm on the next tick.
    onCapturingChanged: {
        if (capturing && !root.armed)
            Qt.callLater(() => {
                if (root.capturing)
                    root.armed = true;
            });
    }
    visible: Session.layerShellDismissal && root.armed

    color: "transparent"

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    aboveWindows: true

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-dismiss"
    // Never take keyboard focus: this window only dismisses, and the open panel
    // must keep the keyboard (its text fields are still being typed into).
    // Only writer: `focusable` writes the same layer property (see PopupBase).
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Capture only while a panel is open on a DIFFERENT output. The owner's own
    // screen is already handled by the panel surface, and the bar there must
    // stay interactive (clicking another tray item swaps the panel in place).
    // Not while the region-select overlay is armed: it is the topmost surface
    // then, and this catcher must never eat the drag (or close the panel the
    // user asked to keep) just because it lives on another output.
    //
    // One string comparison and no `Panels.anyOpen` (itself a binding over
    // openScreen) keeps this out of the derived-property re-entrancy QML
    // reports as a binding loop at startup.
    readonly property string screenName:
        root.modelData ? String(root.modelData.name) : ""
    readonly property bool capturing: Panels.openScreen !== ""
        && Panels.openScreen !== root.screenName
        && !Screenshot.regionActive

    mask: root.capturing ? null : emptyMask

    Region {
        id: emptyMask
        width: 0
        height: 0
    }

    MouseArea {
        anchors.fill: parent
        enabled: root.capturing
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        // Dismisses whichever host is open (not necessarily this screen's), so
        // it goes through the service instead of a local close().
        onClicked: Panels.requestClose()
    }
}
