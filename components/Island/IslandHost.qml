import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components.Popups
import qs.components.Notifications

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

    // ── island toast ─────────────────────────────────────────────────────
    // The newest notification toast doubles as a pseudo-panel: it uses the same
    // seeded growth, resize ease and notch curves, but lives OUTSIDE the
    // IslandPanels registry (so user routing can never open it) and never takes
    // keyboard focus. Only the latest toast is shown — Notifications.maxToasts
    // drops to 1 in island mode, and Bar.qml feeds the queue head here.
    readonly property string toastId: "__toast"
    property var toastEntry: null
    readonly property bool toastShown: root.activeName === root.toastId && root.toastEntry !== null
    readonly property real toastWidth: Notifications.toastWidth

    // ── island OSD ───────────────────────────────────────────────────────
    // Volume / microphone / brightness, a pseudo-panel like the toast. It MUST
    // live here rather than in the bar pill: the pill is drawn in the bar's
    // Top-layer surface, which fullscreen windows cover, so an OSD inside it
    // disappeared behind them. This surface is Overlay-layer like every island
    // panel, so the OSD now pops over fullscreen exactly as the launcher does —
    // and collapses back into the pill when it hides. It keeps the pill's own
    // size, so the seeded shell grows straight out of the resting island.
    readonly property string osdId: "__osd"
    readonly property bool osdShown: root.activeName === root.osdId

    // Neither pseudo-panel may take typing focus: a toast must not interrupt
    // typing, and the standalone OsdPopup has focusGrab false as well. The grab
    // follows whatever is showing — a binding, not an imperative set, so opening
    // a real panel over one restores it by itself.
    readonly property bool focusless: root.activeName === root.toastId
        || root.activeName === root.osdId
    focusGrab: !root.focusless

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

    // The island's shell follows the resting pill's shape: when the island is
    // flush with the screen top (top gap 0) its top edge widens by the same
    // notch radius and joins the edge with the same concave fillet, with the
    // bar's border style/width untouched. With a gap it eases back to the
    // ordinary rounded panel. `notchProgress` is a binding (not an imperative
    // seed) so it is also correct on the very first open after a restart.
    notchCapable: true
    notchRadius: Radii.fixed(Math.round(root.barHeight * 0.64))
    readonly property bool notchFlush: Settings.islandTopInset <= 0 && Settings.effectiveRoundness > 0
    notchProgress: root.notchFlush ? 1 : 0

    // True while the shell is on screen (growing, up, or shrinking back). The
    // bar hides its pill and its blur while this holds: the two draw the same
    // translucent rect, and compositing both would darken the island.
    readonly property bool covered: root.isOpen || root.closing

    // True once this surface has actually swapped a frame. The surface maps
    // lazily, so on the very FIRST open the backing window has to be created
    // and its first frame compiled/presented while the bar pill has already
    // stepped aside (see BarPopup.covered) — which read as the island flashing:
    // the pill vanished, then the island appeared. The bar keeps drawing the
    // identical pill rect until this lands; every later open reuses the mapped
    // surface and hides the pill immediately.
    property bool presented: false

    Item {
        id: windowProbe
        // Attached property: becomes the island's QQuickWindow once this item
        // is attached to it, and notifies on that change.
        readonly property var win: Window.window
    }

    Connections {
        target: windowProbe.win
        function onFrameSwapped() {
            if (root.covered)
                root.presented = true;
        }
    }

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

    // The OSD keeps the pill's own size, so there is no grow-out for the shared
    // content fade to ride on: it owns its fade instead. Kept separate from
    // contentOpacity so the row still fades when the island is already on
    // screen (a toast handing back, a reopen mid-shrink) and so the close fade
    // runs while the shell is still shrinking into the pill.
    property real osdOpacity: 0
    Behavior on osdOpacity {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 180
            easing.type: Easing.OutCubic
        }
    }

    // Staged crossfade with the resting pill content (clock, battery, dots in
    // Bar.qml all fade over 180 ms): the island content only starts fading in
    // once that fade-out has finished, so the two never overlap. Closing runs
    // the reverse — island content fades out during the shrink, the resting
    // content fades back in when the island settles.
    readonly property int restContentFade: 180
    Timer {
        id: contentFadeIn
        interval: Settings.animationsEnabled ? root.restContentFade : 0
        onTriggered: {
            root.contentOpacity = 1;
            if (root.osdShown)
                root.osdOpacity = 1;
        }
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

    // The toast content. Same card the standalone host shows, but flat (no
    // background/border — the island shell supplies its own surface and notch
    // curves) and sized to `toastWidth` x the measured card height, so the
    // shell RESIZES to it. Fixed width so the content does not reflow while the
    // shell eases wider; it is centered and clipped during the grow.
    NotificationToast {
        id: toastCard
        visible: root.toastShown
        entry: root.toastEntry
        flat: true
        width: root.toastWidth
        height: root.toastEntry ? root.toastEntry.cardHeight : 0
        x: Math.round((parent.width - width) / 2)
        y: 0
        opacity: root.contentOpacity
    }

    // The OSD content. It deliberately does NOT size the shell: the island keeps
    // the resting pill's width/height, so the OSD appears inside the pill it
    // grew out of (exactly the look it had when it was drawn in Bar.qml) — the
    // only difference is the SURFACE it now lives on, which is Overlay-layer and
    // therefore above fullscreen windows.
    OsdContent {
        id: osdContent
        barHeight: root.barHeight
        // Mounted for the whole open/close transition (the shell shrink is the
        // rest of the close motion); the OPACITY is the fade, so visibility
        // never depends on the fade's current value.
        visible: root.activeName === root.osdId && (root.isOpen || root.closing)
        width: root.pillWidth
        height: root.pillHeight
        x: Math.round((parent.width - width) / 2)
        y: 0
        opacity: root.osdOpacity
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

    contentWidth: root.toastShown ? root.toastWidth
        : (root.osdShown ? root.pillWidth
        : (root.currentItem ? root.currentItem.contentWidth : 0))
    contentHeight: root.toastShown ? (root.toastEntry ? root.toastEntry.cardHeight : 0)
        : (root.osdShown ? root.pillHeight
        : (root.currentItem ? root.currentItem.contentHeight : 0))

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

    // Show the newest notification toast in the island, resizing the shell to
    // its card size. A user panel that is open (or closing) wins: the toast
    // never replaces it. The OSD does NOT win — a notification is worth more
    // than a volume blip, so the toast takes the island over from it, whether
    // the OSD is still up or already shrinking back (openInternal's reopen
    // path grows from whatever size it reached).
    function showToast(entry) {
        if (!entry)
            return;
        const fromOsd = root.activeName === root.osdId;
        if ((root.isOpen || root.closing) && !fromOsd && root.activeName !== root.toastId)
            return;
        if (root.activeName === root.toastId && root.toastEntry === entry)
            return;
        root.toastEntry = entry;
        if (root.isOpen && root.activeName === root.toastId)
            return;   // already up: content swap, shell size eases to it
        root.activeName = root.toastId;
        root.openInternal();
    }

    function dismissToast() {
        if (!root.toastShown)
            return;
        root.close();
        // Detach the card right away (the shell keeps shrinking into the pill):
        // a toast dismissed by clicking/opening it destroys its entry on the
        // next tick, and a card still bound to it would read freed properties.
        // `close()` already flipped isOpen, so the seeded guard keeps this from
        // disturbing the shrink's target size.
        root.toastEntry = null;
    }

    // Show the island OSD (volume/mic/brightness) as a pseudo-panel: the shell
    // grows out of the pill and collapses back into it on hide. A user panel or
    // a toast that is open (or closing) keeps the island — the OSD never
    // replaces them — and the caller is told so it can fall back.
    // Returns true when the island took the OSD.
    function showOsd(): bool {
        if ((root.isOpen || root.closing) && root.activeName !== root.osdId)
            return false;
        if (root.isOpen && root.activeName === root.osdId) {
            // Already up: only the level/value bindings change. Re-assert the
            // fade target so a level tick never leaves the row dark.
            root.osdOpacity = 1;
            return true;
        }
        root.activeName = root.osdId;
        root.openInternal();
        return true;
    }

    function hideOsd() {
        if (!root.osdShown)
            return;
        root.close();
    }

    // Open (or swap to) an island panel. ensureLoaded runs BEFORE openInternal
    // so the measure it takes already reads the new panel.
    function openPanel(name: string) {
        if (!IslandPanels.has(name))
            return;
        root.ensureLoaded(name);
        // A user panel takes over from a toast: drop the toast reference so its
        // content is not left mounted behind the incoming panel.
        if (root.activeName === root.toastId)
            root.toastEntry = null;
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

    // The OSD can lose the island without a close (a toast or a user panel
    // takes it over): fade the row out in place instead of leaving it on top of
    // the new content.
    onActiveNameChanged: {
        if (root.activeName !== root.osdId)
            root.osdOpacity = 0;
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
            // The OSD has no grow-out to wait for (it is the pill's own size):
            // its fade starts only after the resting pill content has finished
            // fading out (see contentFadeIn), so open is the exact reverse of
            // the close — one fade at a time, never both at once.
            root.osdOpacity = 0;
            contentFadeIn.restart();
            // A toast / OSD is not a user panel: no focus, no Panels bookkeeping.
            if (root.focusless)
                return;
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
        // The OSD fades out while the shell shrinks back into the pill.
        root.osdOpacity = 0;
        // Only a real panel owns the Panels state; dismissing a toast or the OSD
        // must not close a panel opened on another output.
        if (!root.focusless) {
            if (Panels.openScreen === (root.screen ? String(root.screen.name) : ""))
                Panels.openScreen = "";
            if (Panels.current !== "")
                Panels.current = "";
        }
    }

    // Fully closed (the shrink has landed): stop the panel's work and drop it —
    // the island keeps no closed panel state on purpose, unlike the bar's host.
    // `closeSettled`, never `visible`: the surface stays mapped.
    onCloseSettled: {
        if (root.isOpen)
            return;
        // Drop the toast reference too: the card unmounts and the shell returns
        // to the seed size until the next toast/panel.
        root.toastEntry = null;
        const item = root.currentItem;
        if (item)
            item.active = false;
        root.finalizeFade();
        // Drop every panel (the Repeater loaders deactivate and their items are
        // destroyed); activeName is kept so a reopen can rebuild the same one.
        root.loadedNames = [];
    }
}
