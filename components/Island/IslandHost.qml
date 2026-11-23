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
// island is one row there, never an edit here. Like PopupHost it keeps one
// keep-alive loader per panel (created from the registry), so an open-to-open
// swap can crossfade outgoing and incoming content. Unlike PopupHost it tears
// every panel down once the close animation settles — the project wants closed
// panels out of RAM.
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

    // Panels opened in the island follow the BAR's border knob (the pill they
    // grow out of), not the global panel/window width every normal popup uses
    // (PopupBase's default).
    contentBorderWidth: Settings.barBorder

    // True while the shell is on screen (growing, up, or shrinking back). The
    // bar hides its pill and its blur while this holds: the two draw the same
    // translucent rect, and compositing both would darken the island.
    readonly property bool covered: root.isOpen || root.closing

    // Panels currently instantiated. One keep-alive loader per registry row
    // (built from the Repeater below), so a swap can keep the outgoing panel
    // alive while the incoming one fades in. Cleared as soon as the close
    // animation settles, dropping every panel from RAM.
    property var loadedNames: []

    // Outgoing panel of a swap, faded out and parked once its fade ends.
    property Item fadingItem: null

    // Island open/close content fade ONLY. The shell background never fades
    // (it starts as the pill's exact rect and colour, so the grow-out is
    // seamless); this just hides the content's arrival/departure during that
    // motion. Panel-to-panel swaps do NOT touch it — they use the same
    // crossfade as the normal bar host (fadeOut/fadeIn below).
    property real contentOpacity: 0
    Behavior on contentOpacity {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 200
            easing.type: Easing.OutCubic
        }
    }

    // Small head start so the shell has begun unfolding before the content
    // appears; content under a still pill-sized shell reads as a jump-cut.
    Timer {
        id: contentFadeIn
        interval: Settings.animationsEnabled ? 60 : 0
        onTriggered: root.contentOpacity = 1
    }

    function ensureLoaded(name: string) {
        if (!IslandPanels.has(name))
            return;
        if (root.loadedNames.indexOf(name) < 0)
            root.loadedNames = root.loadedNames.concat([name]);
    }

    // One lazy loader per registry entry. `active` is driven by loadedNames so
    // the loader (and the whole panel object) is created on first use and
    // destroyed when the island settles closed.
    Repeater {
        id: panelRepeater
        model: IslandPanels.items

        delegate: Loader {
            required property var modelData
            readonly property string panelName: modelData.id

            anchors.fill: parent
            active: root.loadedNames.indexOf(panelName) >= 0
            source: active ? IslandPanels.fileOf(panelName) : ""
            // Island open/close fade; swap crossfades animate item.opacity.
            opacity: root.contentOpacity

            onLoaded: {
                item.host = root;
                item.barHeight = root.barHeight;
                item.visible = false;
                item.opacity = 1;
            }
        }
    }

    function loaderFor(name: string): var {
        for (let i = 0; i < panelRepeater.count; i++) {
            const loader = panelRepeater.itemAt(i);
            if (loader && loader.panelName === name)
                return loader;
        }
        return null;
    }

    readonly property Item currentItem: {
        const loader = root.loaderFor(root.activeName);
        return loader ? loader.item : null;
    }

    contentWidth: root.currentItem ? root.currentItem.contentWidth : 0
    contentHeight: root.currentItem ? root.currentItem.contentHeight : 0

    onBarHeightChanged: {
        for (let i = 0; i < panelRepeater.count; i++) {
            const loader = panelRepeater.itemAt(i);
            if (loader && loader.item)
                loader.item.barHeight = root.barHeight;
        }
    }

    // Park every loaded panel except the active one, at full opacity so the
    // island's open fade reveals it cleanly.
    function syncVisibility() {
        for (let i = 0; i < panelRepeater.count; i++) {
            const loader = panelRepeater.itemAt(i);
            if (!loader || !loader.item)
                continue;
            loader.item.visible = loader.panelName === root.activeName;
            loader.item.opacity = 1;
        }
        root.finalizeFade();
    }

    // Open (or swap to) an island panel. ensureLoaded runs BEFORE openInternal
    // so the measure it takes already reads the new panel.
    function openPanel(name: string) {
        if (!IslandPanels.has(name))
            return;
        root.ensureLoaded(name);
        if (root.isOpen && root.activeName !== name) {
            root.swapTo(name);
            return;
        }
        root.activeName = name;
        root.syncVisibility();
        root.openInternal();
    }

    // Open-to-open swap: the SAME crossfade and shell size ease as PopupHost.
    // openInternal() early-returns on a live surface, so the incoming panel is
    // activated and focused here instead of in onIsOpenChanged.
    function swapTo(name: string) {
        root.finalizeFade();
        const old = root.currentItem;
        if (old)
            old.active = false;
        root.activeName = name;
        const fresh = root.currentItem;
        if (old && fresh && old !== fresh) {
            root.fadingItem = old;
            fadeOut.target = old;
            fadeOut.restart();
        }
        if (fresh) {
            fresh.visible = true;
            fresh.opacity = 0;
            fresh.active = true;
            fadeIn.target = fresh;
            fadeIn.restart();
            Qt.callLater(() => {
                if (root.isOpen && root.currentItem === fresh)
                    fresh.focusFirst();
            });
        }
    }

    function finalizeFade() {
        fadeOut.stop();
        fadeIn.stop();
        if (root.fadingItem) {
            root.fadingItem.visible = false;
            root.fadingItem.opacity = 1;
            root.fadingItem = null;
        }
    }

    // Swap crossfade, identical timing to PopupHost so a panel change inside
    // the island feels exactly like one in the normal bar host.
    NumberAnimation {
        id: fadeOut
        property: "opacity"
        to: 0
        duration: Settings.animationsEnabled ? 150 : 0
        easing.type: Easing.OutCubic
        onFinished: {
            if (root.fadingItem) {
                // `target` may have been retargeted mid-flight; only park the
                // item this run was fading.
                const done = root.fadingItem;
                if (done !== root.currentItem) {
                    done.visible = false;
                    done.opacity = 1;
                }
                root.fadingItem = null;
            }
        }
    }

    NumberAnimation {
        id: fadeIn
        property: "opacity"
        to: 1
        duration: Settings.animationsEnabled ? 180 : 0
        easing.type: Easing.OutCubic
    }

    // Same contract as PopupHost (the control center walks to sibling panels
    // with this). The island has no seat to glide between, so "in place" is the
    // same crossfade swap.
    function openPanelInPlace(name: string) {
        if (!root.isOpen) {
            root.openPanel(name);
            return;
        }
        if (root.activeName !== name)
            root.openPanel(name);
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
            // Content appears only after the shell has started growing out.
            root.contentOpacity = 0;
            contentFadeIn.restart();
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
        // Fade the content out while the shell shrinks back into the pill (the
        // shrink itself is the rest of the motion). Any in-flight swap fade is
        // cancelled so it cannot resurrect a panel over the closing shell.
        contentFadeIn.stop();
        root.finalizeFade();
        root.contentOpacity = 0;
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
        root.finalizeFade();
        // Drop every panel (the Repeater loaders deactivate and their items are
        // destroyed); activeName is kept so a reopen can rebuild the same one.
        root.loadedNames = [];
    }
}