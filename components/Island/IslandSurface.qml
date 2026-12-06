import QtQuick
import QtQuick.Effects
import Quickshell
import qs.services
import qs.components.Popups
import qs.components.Notifications

// The dynamic island, drawn INSIDE the bar's own PanelWindow.
//
// One surface, one shell: the resting pill's rect is the island's seed, the
// shell grows out of it to the panel's size and shrinks back into it. There is
// no second window and no handover, so the fill, border, notch shape, shadow,
// blur region, mask and content swap are all one scene committed one frame.
//
// Layer: Bar.qml owns the window and binds WlrLayershell.layer to Top at rest
// and Overlay from the open REQUEST until the close settles (panels/OSD/toasts
// must draw above a fullscreen window, and the switch must land before the
// first grown frame). The bar surface is full screen height in island mode, so
// growing the shell never resizes the layer surface.
//
// Content contract (same as PopupHost/PopupBase): each panel exposes
//   contentWidth/contentHeight  size the shell reads and its item is sized to
//   active                      true while it is the shown panel
//   host                        back-pointer for close()/suspendGrab()
//   focusFirst()                keyboard focus entry
// Panels are lazy-loaded per registry row and destroyed when the island
// settles closed (the project wants closed panels out of RAM).
Item {
    id: root

    // The bar window: screen, window contentItem for popup mapping, and the
    // Hyprland grab target.
    property var anchorWindow: null
    readonly property var screen: anchorWindow ? anchorWindow.screen : null
    // Mapping base for TrayPanel's menu cell hit-test (window coords).
    readonly property var contentItem: anchorWindow ? anchorWindow.contentItem : null

    property int barHeight: Settings.barHeight

    // ── open/close state ─────────────────────────────────────────────────
    property string activeName: ""
    property bool isOpen: false
    // Invalidates a pending first-open tick (Qt.callLater) when the island is
    // closed or the mode/screenshot changes before it runs.
    property int openToken: 0
    // Regions handed to the bar window. A component's ids are not visible from
    // outside, so expose the objects (Bar.qml binds mask and
    // BackgroundEffect.blurRegion to them). Assigned in Component.onCompleted:
    // an id is not notifiable, so a binding to it could be evaluated before the
    // child exists and never update.
    property var blurRegion: null
    property var shellMask: null
    property var emptyMask: null
    // True while the shell is shrinking back into the pill. Keeps the shell
    // visible and its size Behaviors armed; layerOverlay stays set until this
    // clears (closeTimer drops both).
    property bool closing: false
    readonly property bool shellShown: root.isOpen || root.closing
    // True from the moment an island content is requested until the close
    // settles. Bar.qml binds WlrLayershell.layer to this instead of shellShown:
    // the surface must already be Overlay BEFORE the pill starts growing, not
    // a commit after the first grown frame (which read as the panel only
    // coming above a fullscreen window once its open animation had finished).
    property bool layerOverlay: false

    // ── geometry ─────────────────────────────────────────────────────────
    // The resting pill rect is the ONE seed. The bar's pill draws at this size
    // and this shell starts/ends here, so the two can never drift.
    readonly property real pillWidth: Settings.islandWidth(root.width)
    readonly property real pillHeight: root.barHeight
    readonly property real seedWidth: root.pillWidth
    readonly property real seedHeight: root.pillHeight
    readonly property real seedRadius: Radii.pill(root.pillHeight)

    // Target shell size. The shell eases toward these (Behaviors on the shell),
    // so opening, closing and panel-to-panel swaps are one continuous motion.
    property real settledWidth: root.seedWidth
    property real settledHeight: root.seedHeight
    property real shellRadius: root.seedRadius
    Behavior on shellRadius {
        enabled: (root.isOpen || root.closing) && Settings.animationsEnabled
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }

    readonly property real radius: Radii.fixed(32)
    readonly property real notchRadius:
        Radii.fixed(Math.round(root.barHeight * 0.64))
    readonly property bool notchFlush:
        Settings.islandTopInset <= 0 && Settings.effectiveRoundness > 0
    property real notchProgress: root.notchFlush ? 1 : 0
    Behavior on notchProgress {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }

    // ── pseudo-panels ────────────────────────────────────────────────────
    readonly property string toastId: "__toast"
    property var toastEntry: null
    readonly property bool toastShown:
        root.activeName === root.toastId && root.toastEntry !== null
    readonly property real toastWidth: Notifications.toastWidth

    readonly property string osdId: "__osd"
    readonly property bool osdShown: root.activeName === root.osdId

    // Neither pseudo-panel may take typing focus: a toast must not interrupt
    // typing and the standalone OSD is focusless too. The grab follows what is
    // showing (declarative), so a real panel over one restores it by itself.
    readonly property bool focusless: root.activeName === root.toastId
        || root.activeName === root.osdId
    property bool focusGrab: !root.focusless
    property bool grabSuspended: false

    // Panels opened ON TOP of another (control center -> a tile's panel) push
    // the panel they cover here. dismiss() pops one level (Esc); close() still
    // closes everything (Ctrl+C, outside click). Cleared whenever we close.
    property var panelBackStack: []

    function dismiss(): void {
        const n = root.panelBackStack.length;
        if (root.isOpen && n > 0) {
            const prev = root.panelBackStack[n - 1];
            root.panelBackStack = root.panelBackStack.slice(0, n - 1);
            root.openPanel(prev);
            Panels.current = prev;
            return;
        }
        root.close();
    }

    // ── screenshot freeze ────────────────────────────────────────────────
    // The freeze overlay must win: a panel open when the region selector maps
    // must not draw above the frozen frame (and a later layer switch must not
    // put it there). Close outright; nothing reopens after the selection.
    readonly property bool frozenOut: Screenshot.regionActive
    Connections {
        target: Screenshot
        function onRegionActiveChanged() {
            if (Screenshot.regionActive)
                root.closeImmediate();
        }
    }

    readonly property bool grabbing: root.isOpen && root.focusGrab
        && !root.grabSuspended && !root.frozenOut
    // niri and dwl have no grab protocol: the surface itself keeps exclusive
    // keyboard focus while open (same contract as PopupBase).
    readonly property bool layerKeyboardHeld: root.isOpen && root.focusGrab
        && !root.frozenOut

    // ── content ──────────────────────────────────────────────────────────
    property real contentOpacity: 0
    Behavior on contentOpacity {
        enabled: (root.isOpen || root.closing) && Settings.animationsEnabled
        NumberAnimation {
            duration: 200
            easing.type: Easing.OutCubic
        }
    }

    property real osdOpacity: 0
    Behavior on osdOpacity {
        enabled: (root.isOpen || root.closing) && Settings.animationsEnabled
        NumberAnimation {
            duration: 180
            easing.type: Easing.OutCubic
        }
    }

    // Panels currently instantiated: one lazy loader per registry row, cleared
    // as soon as the close animation settles.
    property var loadedNames: []
    // Outgoing panel of a swap, fading out.
    property Item fadingItem: null

    readonly property Item currentItem: {
        const loader = root.loaderFor(root.activeName);
        return loader ? loader.item : null;
    }

    readonly property real contentWidth: root.toastShown
        ? root.toastWidth
        : (root.osdShown ? root.pillWidth
        : (root.currentItem ? root.currentItem.contentWidth : 0))
    readonly property real contentHeight: root.toastShown
        ? (root.toastEntry ? root.toastEntry.cardHeight : 0)
        : (root.osdShown ? root.pillHeight
        : (root.currentItem ? root.currentItem.contentHeight : 0))

    // Swaps and late layout changes ease the shell to the new content size.
    // While closed/closing the targets are frozen so a deactivated panel cannot
    // yank the shell away from its seed mid-shrink.
    onContentWidthChanged: {
        if (root.isOpen)
            root.settledWidth = root.contentWidth;
    }
    onContentHeightChanged: {
        if (root.isOpen)
            root.settledHeight = root.contentHeight;
    }

    // ── shell visuals ────────────────────────────────────────────────────
    // Fill, border and notch are one NotchOutline. The hit-test catcher is
    // under everything; the shell carries the clipped content; shadows and the
    // outline are siblings so the shell's clip never cuts them.
    MouseArea {
        z: -1
        anchors.fill: parent
        visible: Session.layerShellDismissal && root.grabbing
        enabled: visible
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: root.close()
    }

    // Notch-aware drop shadow, same shapes as the resting pill at the seed.
    RectangularShadow {
        id: rectShadow
        visible: Settings.shadowsEnabled && root.shellShown
            && !root.frozenOut && root.notchProgress <= 0.001
        anchors {
            top: shell.top
            horizontalCenter: shell.horizontalCenter
        }
        width: shell.width
        height: shell.height
        radius: root.shellRadius
        topLeftRadius: root.shellRadius * (1 - root.notchProgress)
        topRightRadius: root.shellRadius * (1 - root.notchProgress)
        blur: Settings.shadowSoftness
        spread: Settings.shadowSpread
        offset: Qt.vector2d(Settings.shadowOffsetX, Settings.shadowOffsetY)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    NotchShadow {
        id: notchShadow
        visible: Settings.shadowsEnabled && root.shellShown
            && !root.frozenOut && root.notchProgress > 0.001
        anchors {
            top: shell.top
            horizontalCenter: shell.horizontalCenter
        }
        width: shell.width
        height: shell.height
        radius: root.shellRadius
        notchRadius: root.notchRadius
        notchProgress: root.notchProgress
        blur: Settings.shadowSoftness
        spread: Settings.shadowSpread
        offset: Qt.vector2d(Settings.shadowOffsetX, Settings.shadowOffsetY)
        color: Qt.rgba(0, 0, 0, 0.4)
    }

    NotchOutline {
        id: notchShell
        visible: root.shellShown
        anchors {
            top: shell.top
            horizontalCenter: shell.horizontalCenter
        }
        bodyWidth: shell.width
        bodyHeight: shell.height
        radius: root.shellRadius
        notchRadius: root.notchRadius
        notchProgress: root.notchProgress
        fillColor: Settings.surface(Colors.surface)
        borderColor: Settings.borderColor
        borderWidth: Settings.barBorder
    }

    // Ctrl+C closes the island outright from any panel depth; Esc only steps
    // back one level. Text fields keep their copy shortcut via ShortcutOverride.
    Shortcut {
        sequence: "Ctrl+C"
        context: Qt.WindowShortcut
        enabled: root.isOpen && !root.focusless
        onActivated: root.close()
    }

    Item {
        id: shell
        visible: root.shellShown
        anchors {
            top: parent.top
            topMargin: Settings.islandTopInset
            horizontalCenter: parent.horizontalCenter
        }
        width: root.settledWidth
        height: root.settledHeight
        clip: true
        focus: root.isOpen
        Keys.onEscapePressed: root.dismiss()

        Behavior on width {
            enabled: (root.isOpen || root.closing) && Settings.animationsEnabled
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }
        Behavior on height {
            enabled: (root.isOpen || root.closing) && Settings.animationsEnabled
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        // Swallow clicks on the panel's own area (background, padding, blank
        // space between rows). Declared FIRST so it sits under every content
        // item; outside clicks are the bar surface's mask/catcher job.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        }

        // One lazy loader per registry entry. Its item is sized to the size the
        // panel REPORTS (not the shell), so the shell clips it symmetrically
        // from both sides while it opens/shrinks instead of the content
        // reflowing or sliding to the right.
        Repeater {
            id: panelRepeater
            model: IslandPanels.items

            delegate: Loader {
                required property var modelData
                readonly property string panelName: modelData.id

                active: root.loadedNames.indexOf(panelName) >= 0
                source: active ? IslandPanels.fileOf(panelName) : ""
                width: item ? item.contentWidth : 0
                height: item ? item.contentHeight : 0
                x: Math.round((parent.width - width) / 2)
                y: 0
                opacity: root.contentOpacity

                onLoaded: {
                    item.host = root;
                    item.barHeight = root.barHeight;
                    item.visible = false;
                    item.opacity = 1;
                }
            }
        }

        // The newest toast, drawn flat inside the island: the shell supplies
        // the surface and notch curves, and the card's measured height is what
        // the shell grows to.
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

        // Volume / microphone / brightness. It deliberately keeps the pill's
        // size, so there is no grow-out: only the opacity fades.
        OsdContent {
            id: osdContent
            barHeight: root.barHeight
            visible: root.activeName === root.osdId && root.shellShown
            width: root.pillWidth
            height: root.pillHeight
            x: Math.round((parent.width - width) / 2)
            y: 0
            opacity: root.osdOpacity
        }
    }

    // Blur region of the shell, rebuilt from the ANIMATED geometry every frame.
    // Bar.qml exposes this for island mode and the resting pill's own region
    // otherwise; at the seed the two are identical.
    PanelBlurRegion {
        id: blurRegionItem
        bodyX: shell.x
        bodyY: shell.y
        bodyWidth: shell.width
        bodyHeight: shell.height
        shellRadius: root.shellRadius
        notchCapable: true
        notchRadius: root.notchRadius
        notchProgress: root.notchProgress
    }

    Region {
        id: shellMaskRegion
        item: shell
    }
    Region {
        id: emptyMaskRegion
        width: 0
        height: 0
    }

    Component.onCompleted: {
        root.blurRegion = blurRegionItem;
        root.shellMask = shellMaskRegion;
        root.emptyMask = emptyMaskRegion;
    }

    // Focus sink for close(): parking focus on a plain Item makes the IME see
    // `!inputMethodAccepted()` and really disable the old text input before the
    // panel's field disappears (same contract as PopupBase).
    Item {
        id: inputSink
    }

    // Hyprland grab. Loaded by string URL so a niri/dwl session never compiles
    // the module; the bar surface is the grab target.
    Loader {
        id: grabLoader
        source: Session.layerShellDismissal ? "" : "../Popups/PopupGrabHyprland.qml"
        onLoaded: {
            item["window"] = Qt.binding(() => root.anchorWindow);
            item["active"] = Qt.binding(() => root.grabbing);
            item["cleared"].connect(root.close);
        }
    }

    Timer {
        id: closeTimer
        interval: Settings.animationsEnabled ? 260 : 0
        onTriggered: {
            root.closing = false;
            root.layerOverlay = false;
            root.closeSettled();
            // Drop the toast card and every loaded panel (the Repeater
            // deactivates and destroys their items).
            root.toastEntry = null;
            const item = root.currentItem;
            if (item)
                item.active = false;
            root.finalizeFade();
            root.loadedNames = [];
        }
    }

    // Swap crossfade, same timing as PopupHost.
    NumberAnimation {
        id: fadeOut
        property: "opacity"
        to: 0
        duration: Settings.animationsEnabled ? 150 : 0
        easing.type: Easing.OutCubic
        onFinished: {
            if (root.fadingItem) {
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

    signal closeSettled()

    // ── routing / lifecycle ─────────────────────────────────────────────
    function loaderFor(name: string): var {
        for (let i = 0; i < panelRepeater.count; i++) {
            const loader = panelRepeater.itemAt(i);
            if (loader && loader.panelName === name)
                return loader;
        }
        return null;
    }

    function ensureLoaded(name: string) {
        if (!IslandPanels.has(name))
            return;
        if (root.loadedNames.indexOf(name) < 0)
            root.loadedNames = root.loadedNames.concat([name]);
    }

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

    function finalizeFade() {
        fadeOut.stop();
        fadeIn.stop();
        if (root.fadingItem) {
            root.fadingItem.visible = false;
            root.fadingItem.opacity = 1;
            root.fadingItem = null;
        }
    }

    function openInternal() {
        // Already open: leave the shell alone; the content size bindings ease
        // it to whatever the new active content reports.
        if (root.isOpen)
            return;
        // Take the Overlay layer NOW, one tick before the seed/grow below. The
        // layer change is double-buffered, so doing it in the same tick as the
        // first grown frame read as the island only coming above fullscreen
        // after its opening animation.
        root.layerOverlay = true;
        const reopen = root.closing;
        root.closing = false;
        closeTimer.stop();
        if (reopen) {
            // Reopening during the close shrink: keep the surface at Overlay
            // (never drop shellShown for a tick) and grow from the CURRENT
            // animated rect. The content is already measured.
            root.isOpen = true;
            root.settledWidth = root.contentWidth;
            root.settledHeight = root.contentHeight;
            root.shellRadius = root.radius;
            root.contentOpacity = 1;
            if (root.osdShown)
                root.osdOpacity = 1;
            return;
        }
        // Seed while the shell is still hidden, so the first visible frame is
        // the pill's exact rect and the Behaviors animate from it.
        root.settledWidth = root.seedWidth;
        root.settledHeight = root.seedHeight;
        root.shellRadius = root.seedRadius;
        root.contentOpacity = 0;
        root.osdOpacity = 0;
        const token = ++root.openToken;
        Qt.callLater(() => {
            // A closeImmediate (mode switch, screenshot) or a newer open owns
            // the island now; never pop it open behind that.
            if (token !== root.openToken || root.frozenOut
                    || !Settings.dynamicIslandMode)
                return;
            root.isOpen = true;
            root.settledWidth = root.contentWidth;
            root.settledHeight = root.contentHeight;
            root.shellRadius = root.radius;
            root.contentOpacity = 1;
            if (root.osdShown)
                root.osdOpacity = 1;
        });
    }

    function close() {
        root.openToken++;
        root.panelBackStack = [];
        if (!root.isOpen) {
            // A pending first-open tick: cancel it and drop the early layer
            // switch. A real close (closing) keeps Overlay until the shrink
            // settles in closeTimer.
            if (!root.closing)
                root.layerOverlay = false;
            return;
        }
        root.closing = true;
        root.settledWidth = root.seedWidth;
        root.settledHeight = root.seedHeight;
        root.shellRadius = root.seedRadius;
        root.isOpen = false;
        root.contentOpacity = 0;
        root.osdOpacity = 0;
        // Park focus off the panel's text field before it goes away.
        inputSink.forceActiveFocus();
        closeTimer.start();
    }

    // Screenshot freeze: no animation, no reopen, layer back to Top in the same
    // frame (layerOverlay false drives Bar.qml's layer binding).
    function closeImmediate() {
        root.openToken++;
        root.panelBackStack = [];
        root.layerOverlay = false;
        if (!root.shellShown)
            return;
        closeTimer.stop();
        root.closing = false;
        if (root.isOpen)
            root.isOpen = false;
        else
            root.finalizeFade();
        root.contentOpacity = 0;
        root.osdOpacity = 0;
        root.toastEntry = null;
        const item = root.currentItem;
        if (item)
            item.active = false;
        root.loadedNames = [];
        inputSink.forceActiveFocus();
    }

    function suspendGrab(suspended: bool) {
        root.grabSuspended = suspended;
    }

    function openPanel(name: string) {
        if (!IslandPanels.has(name) || root.frozenOut)
            return;
        root.ensureLoaded(name);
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

    function swapTo(name: string) {
        root.finalizeFade();
        root.ensureLoaded(name);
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

    function openPanelInPlace(name: string) {
        if (!root.isOpen) {
            root.openPanel(name);
            return;
        }
        if (root.activeName !== name) {
            // Drill-down: remember what this panel covers so Esc can return.
            if (root.activeName !== "")
                root.panelBackStack = root.panelBackStack.concat([root.activeName]);
            root.openPanel(name);
        }
    }

    function togglePanel(name: string) {
        if (root.isOpen && root.activeName === name)
            root.close();
        else
            root.openPanel(name);
    }

    function showToast(entry) {
        if (!entry || root.frozenOut)
            return;
        const fromOsd = root.activeName === root.osdId;
        if ((root.isOpen || root.closing) && !fromOsd
                && root.activeName !== root.toastId)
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
        // Detach the card right away: a dismissed toast's entry may be
        // destroyed on the next tick and a bound card would read freed fields.
        root.toastEntry = null;
    }

    function showOsd(): bool {
        if (root.frozenOut)
            return false;
        if ((root.isOpen || root.closing) && root.activeName !== root.osdId)
            return false;
        if (root.isOpen && root.activeName === root.osdId) {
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

    onActiveNameChanged: {
        // A real panel taking the island over from an OSD/toast does not flip
        // isOpen, so claim the screen here as well: the other outputs'
        // DismissCatcher must not capture THIS output and swallow the panel
        // behind it.
        if (root.isOpen && root.activeName !== root.toastId
                && root.activeName !== root.osdId)
            Panels.openScreen = root.screen ? String(root.screen.name) : "";
        if (root.activeName !== root.osdId)
            root.osdOpacity = 0;
    }

    onIsOpenChanged: {
        if (root.isOpen) {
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
        // Closing: the panel stays active (and keeps its content) until the
        // shrink settles; only the keyboard ownership and Panels bookkeeping
        // drop now.
        root.finalizeFade();
        root.contentOpacity = 0;
        root.osdOpacity = 0;
        if (!root.focusless) {
            if (Panels.openScreen === (root.screen ? String(root.screen.name) : ""))
                Panels.openScreen = "";
            if (Panels.current !== "")
                Panels.current = "";
        }
    }

    onBarHeightChanged: {
        for (let i = 0; i < panelRepeater.count; i++) {
            const loader = panelRepeater.itemAt(i);
            if (loader && loader.item)
                loader.item.barHeight = root.barHeight;
        }
    }
}
