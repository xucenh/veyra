import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components.Popups

// The dynamic island's shared popup surface. ONE PanelWindow per bar that hosts
// whichever island panel is open, expanding out of the bar's island PILL and
// back into it.
//
// Why a separate surface from PopupHost: that host is anchored BELOW the bar and
// slides in from there, which is the wrong motion for an island and would leave
// the pill on screen next to it. This one is pinned to the pill's own top edge
// and seeded with its exact rect (PopupBase.openSeedWidth), so opening reads as
// the pill unfolding. It is an Overlay-layer surface and `exclusiveZone: 0`, so
// it draws OVER windows and never moves them — the bar keeps the whole
// reservation (see Bar.qml and BarPopup.qml's expansion contract).
//
// Panels are DATA-DRIVEN from services/IslandPanels.qml: adding a panel to the
// island is one row there, never an edit here. Unlike PopupHost (thirteen
// hand-written keep-alive loaders), this host has ONE loader and tears the panel
// down once its close animation settles — an island panel holds no state worth
// keeping while closed, and the project wants closed panels out of RAM.
PopupBase {
    id: root

    // Registry id of the shown panel ("" = none). Set by openPanel(); kept
    // after close so a reopen can restore instantly.
    property string activeName: ""

    // The bar's island pill rect, the seed for every open. Both come from
    // Settings, which is also what BarPopup draws from — they can never drift.
    readonly property real pillWidth: {
        const scr = root.screen || (root.anchorWindow ? root.anchorWindow.screen : null);
        return Settings.islandWidth(scr ? scr.width : 1920);
    }
    readonly property real pillHeight: Settings.barHeight

    // Grow out of the pill: width, height and its fully-round corners.
    openSeedWidth: root.pillWidth
    openSeedHeight: root.pillHeight
    openSeedRadius: Radii.pill(root.pillHeight)

    // Pill top is the island's top gap above the screen edge. The surface is
    // pinned to the screen edge (margin 0, never negative — layer-shell margins
    // are unsigned) and the shell's own top margin lands it on the pill.
    surfaceTopMargin: 0
    shellTopMargin: Settings.islandTopInset

    barHeight: Settings.barHeight

    // The pill is not part of this surface (it lives in the bar). Its background
    // is solid `Settings.surface(Colors.surface)` and this shell draws the same
    // color over the same rect, so the swap at the seed is invisible while the
    // panel grows.
    contentColor: Colors.surface

    // True while the shell is on screen (growing, up, or shrinking back). The
    // bar hides its pill and its blur while this holds: the two draw the same
    // translucent rect, and compositing both would darken the island.
    readonly property bool covered: root.isOpen || root.closing

    // A panel should exist in memory. Set on open, cleared once the close
    // animation has settled (never while `isOpen`), so a reopen mid-shrink keeps
    // the same instance instead of recreating it.
    property bool wanted: false

    // One loader, sourced from the registry. `source` is a binding, so `active`
    // must be derived too (assigning active directly would break the binding):
    // it stays true through the closing shrink, then the panel is destroyed.
    Loader {
        id: panelLoader
        anchors.fill: parent
        active: root.wanted || root.isOpen || root.closing
        source: root.activeName === "" ? "" : IslandPanels.fileOf(root.activeName)
        onLoaded: {
            item.host = root;
            item.barHeight = root.barHeight;
            item.visible = true;
        }
    }

    readonly property Item currentItem: panelLoader.item

    contentWidth: root.currentItem ? root.currentItem.contentWidth : 0
    contentHeight: root.currentItem ? root.currentItem.contentHeight : 0

    onBarHeightChanged: {
        if (panelLoader.item)
            panelLoader.item.barHeight = root.barHeight;
    }

    // Open (or swap to) an island panel. The loader is activated synchronously
    // BEFORE openInternal, so the measure it takes already reads the new panel.
    function openPanel(name: string) {
        if (!IslandPanels.has(name))
            return;
        root.wanted = true;
        root.activeName = name;
        root.openInternal();
    }

    function togglePanel(name: string) {
        if (root.isOpen && root.activeName === name)
            root.close();
        else
            root.openPanel(name);
    }

    // Same routing contract as PopupHost, with one difference: the CONTENT is
    // deactivated on closeSettled, not here. Deactivating at close-start would
    // empty the panel (launcher rows, list model) while it is still visibly
    // shrinking into the pill.
    //
    // Panels openScreen/current bookkeeping is duplicated from PopupHost on
    // purpose: it tells the OTHER outputs to start dismissing, and the next
    // same-name toggle must see current === "" or the user has to press twice.
    onIsOpenChanged: {
        if (root.isOpen) {
            Panels.openScreen = root.screen ? String(root.screen.name) : "";
            const item = root.currentItem;
            if (item) {
                item.active = true;
                Qt.callLater(() => {
                    if (root.isOpen && root.currentItem === item)
                        item.focusFirst();
                });
            }
            return;
        }
        if (Panels.openScreen === (root.screen ? String(root.screen.name) : ""))
            Panels.openScreen = "";
        if (Panels.current !== "")
            Panels.current = "";
    }

    // Fully closed (the shrink has landed): stop the panel's work and drop it —
    // the island keeps no closed panel state on purpose, unlike the bar's host.
    // `closeSettled`, never `visible`: the surface stays mapped.
    onCloseSettled: {
        if (root.isOpen)
            return;
        const item = root.currentItem;
        if (item)
            item.active = false;
        root.wanted = false;
    }
}