import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components.Popups
import qs.components.Island

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    // The bar's layer surface is ALWAYS full-width and flush to the top edge:
    // floating is drawn INSIDE it by BarPopup (inset pill). Margins are
    // deliberately NOT used — a margin change on an already-mapped surface is
    // not reliably re-applied (the surface keeps the margins of its first
    // frame), so a restart with `barFloating: false` in settings.json left the
    // bar inset but with square corners. It also keeps the surface from ever
    // being reconfigured on a toggle (the Qt 6.12 screen-change crash class).
    anchors {
        top: true
        left: true
        right: true
    }

    // Fixed at the resting bar's own footprint in normal mode, full screen
    // height in island mode so the island can grow inside THIS surface without
    // ever resizing a mapped layer surface (a reconfigure is the flash class
    // this repo avoids). Keep the 40 in sync with BarPopup.elevationMargin.
    readonly property int restingSurfaceHeight: Settings.barMax
        + Settings.barTopGapMax + 40
    implicitHeight: Settings.dynamicIslandMode && bar.screen
        ? Math.max(bar.screen.height, bar.restingSurfaceHeight)
        : bar.restingSurfaceHeight
    // The pill itself draws the bar (BarPopup below). The surface stays
    // transparent; `mask` keeps everything outside the visible shell
    // click-through.
    color: "transparent"
    // One surface, two layers. At rest the bar is Top-layer (above normal
    // windows, under fullscreen ones — the bar hides under fullscreen by
    // design). From the moment an island panel/OSD/toast starts opening until
    // its close settles it switches to Overlay on the SAME surface, so the
    // island draws above a fullscreen window from its first frame.
    // `set_layer` is double-buffered and quickshell sends it on commit; niri
    // re-arranges the layer map on every commit, so nothing is unmapped,
    // remapped or resized for the switch.
    //
    // `aboveWindows` is deliberately NOT set: it writes the same layer property
    // and two writers made the last evaluation win.
    WlrLayershell.layer: (Settings.dynamicIslandMode && islandSurface.layerOverlay)
        ? WlrLayer.Overlay : WlrLayer.Top
    // Keyboard focus follows the island panel, with the same rules as PopupBase:
    // niri and dwl take exclusive focus while a real panel is open (its
    // type-to-filter needs it); Hyprland relies on its grab helper and uses
    // on-demand. Closed, OSD and toast keep None.
    WlrLayershell.keyboardFocus: Session.layerShellDismissal
        ? (islandSurface.layerKeyboardHeld
            ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None)
        : (islandSurface.grabbing
            ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)
    // Stable layer namespace, matched by niri's shell-blur layer rule (see
    // veyra look.rs: xray false for the bar + every panel).
    WlrLayershell.namespace: "quickshell-bar"
    // Reserve exactly the visible resting bar: the surface is taller (shadow
    // frame / island headroom), so implicitHeight would over-reserve. A
    // floating pill's top gap is INSIDE the reservation (windows must start
    // below the pill's bottom edge, otherwise a gapless niri layout puts the
    // window's top row under the pill).
    //
    // Island mode shrinks the pill HORIZONTALLY only; its bottom edge is still
    // barHeight + top gap, so the reservation is unchanged and tiled windows
    // keep their position. NEVER feed the expanded/animated island geometry into
    // this value: exclusiveZone is what moves windows, and the island is meant
    // to grow OVER them, not push them down.
    exclusiveZone: Settings.barHeight + ((Settings.barFloating || Settings.dynamicIslandMode) ? Settings.barTopGap : 0)

    // Input follows what is actually drawn: the resting pill, the island shell
    // while it is open (the whole surface while the niri/dwl click-outside
    // catcher is armed), or nothing while the shell is shrinking — that shrink
    // is visual only and clicks must pass through. The transparent shadow frame
    // is always click-through.
    Region {
        id: pillMask
        item: barPopup.contentBase
    }
    mask: !Settings.dynamicIslandMode || !islandSurface.shellShown
        ? pillMask
        : !islandSurface.isOpen
            ? islandSurface.emptyMask
            : (Session.layerShellDismissal && islandSurface.grabbing)
                ? null
                : islandSurface.shellMask

    // Output name of this bar's screen (Hyprland monitor name / niri output),
    // resolved through the session backend so no compositor module is imported
    // here. Used to keep the OSD (and other focus-following UI) on the focused
    // output's bar only.
    readonly property string monitorName: Session.ops ? Session.ops.outputNameFor(screen) : ""

    // The focused-output gate shared by both OSD presentations: the standalone
    // popup (below the bar) and, in dynamic island mode, the island surface.
    readonly property bool osdOnThisOutput: bar.monitorName !== "" && Session.focusedOutputName === bar.monitorName

    // Island toast: the newest queue entry while it is actually on screen.
    // Notifications.maxToasts drops to 1 in island mode, so the queue head is
    // the ONLY toast; older arrivals were already evicted. Null otherwise, and
    // the host dismisses itself.
    readonly property var islandToast: {
        if (!Settings.dynamicIslandMode || !bar.osdOnThisOutput)
            return null;
        const q = Notifications.queue;
        if (q.length === 0)
            return null;
        const head = q[0];
        if (!head)
            return null;
        if (head.toastState === "visible")
            return head;
        // A fresh arrival momentarily sits at the head as "waiting" before
        // Notifications.fill() promotes it. Keep the current visible toast
        // instead of blinking the island closed; the next evaluation hands over
        // the new head.
        if (head.toastState === "waiting")
            return q.find(e => e.toastState === "visible") || null;
        return null;
    }

    // Left inset of the island's workspace dots (also subtracted from their
    // available width), so the first dot clears the pill's rounded end instead
    // of hugging it.
    readonly property real islandWorkspaceInset: Math.round(Settings.barHeight * 0.45)

    // Horizontal inset of the first bar item, chosen to equal the vertical gap
    // WorkspaceStrip leaves around its pills ((barHeight - normalSize)/2, with
    // normalSize = round(barHeight * 0.56)): the focus pill then sits the same
    // distance from the bar's left edge as from its top/bottom, at every bar
    // height (a fixed 8 px only matched at the default 36).
    readonly property int contentInset: {
        const h = Settings.barHeight;
        return Math.round((h - Math.round(h * 0.56)) / 2);
    }

    // Loaded widget instances, keyed by kind, merged from the three zones. Used
    // by the popup host anchors and the taskbar tip (both need the REAL item,
    // which now only exists while its widget is enabled).
    readonly property var widgetsById: Object.assign({}, zoneLeft.widgetMap, zoneCenter.widgetMap, zoneRight.widgetMap)

    readonly property var taskbarItem: bar.widgetsById.taskbar || null

    readonly property bool holdActive: Session.isNiri && bar.monitorName !== "" && Session.focusedOutputName === bar.monitorName && (Panels.anyOpen || Polkit.active || (bar.taskbarItem !== null && bar.taskbarItem.menuKey !== ""))

    // The bar pill, drawn directly in this panel surface (NOT a PopupWindow:
    // the overview skips xdg-popups, so a popup pill vanished there). Hosts
    // all bar content; its geometry is panel-local, which is what PopupBase
    // seat math maps against via `contentBase`.
    BarPopup {
        id: barPopup
        anchors.fill: parent
        barHeight: Settings.barHeight
        panelWidth: bar.width
        // The island shell is drawn by THIS surface now, seeded with the pill's
        // exact rect. When the shell is up the pill steps aside in the same
        // frame so the translucent fill is not composited twice: the fill,
        // border and shadow are swapped with the shell's (identical at the
        // seed), while the clock/dots/battery fade out behind the shell fill.
        // When the shell lands back on the pill the reverse happens in the same
        // frame; the resting content fades back in only then.
        covered: islandSurface.shellShown
        backgroundCovered: islandSurface.shellShown

        // The three zones render Settings.barLeft/barCenter/barRight in order.
        // Widgets not listed there do not exist at all (BarWidget is a Loader),
        // so hiding one frees its whole QML object.
        BarZone {
            id: zoneLeft
            zone: "left"
            anchors.left: parent.left
            anchors.leftMargin: bar.contentInset
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            barHeight: Settings.barHeight
            screen: bar.screen
            panelOpen: popupHost.isOpen
            activePanel: popupHost.activeName
            onActivated: id => bar.toggleHostPanel(BarWidgets.panelOf(id))
        }

        BarZone {
            id: zoneCenter
            zone: "center"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1
            barHeight: Settings.barHeight
            screen: bar.screen
            panelOpen: popupHost.isOpen
            activePanel: popupHost.activeName
            // niri: niri reports no focused window while a popup owns the
            // keyboard, so the focus circle would vanish under an open panel.
            // Hold it on the last focused window while any of the shell's
            // popups is up, only on the focused monitor (otherwise every bar
            // resurrects its own stale focus window). Hyprland keeps its active
            // window through the grab, so the hold stays off there.
            holdActive: bar.holdActive
            onActivated: id => bar.toggleHostPanel(BarWidgets.panelOf(id))
        }

        BarZone {
            id: zoneRight
            zone: "right"
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1
            barHeight: Settings.barHeight
            screen: bar.screen
            panelOpen: popupHost.isOpen
            activePanel: popupHost.activeName
            onActivated: id => bar.toggleHostPanel(BarWidgets.panelOf(id))
        }

        // The island pill is empty (its zones list everything out) except for
        // the clock, which sits dead center as the single resting glyph. It
        // yields to whatever the island surface draws (a panel, the OSD or a
        // toast): the shell is seeded with this same pill rect in THIS surface,
        // and `covered` hides the pill while the shell is up. The fade runs
        // behind the shell's translucent fill, so the clock dissolves into the
        // island instead of popping.
        Clock {
            id: islandClock
            visible: Settings.dynamicIslandMode
            anchors.centerIn: parent
            barHeight: Settings.barHeight
            // Fades back in only after the island shell has landed on the pill
            // (covered clears at closeSettled); the pill fill appears with the
            // shrinking shell, so only the clock needs to ease in.
            opacity: barPopup.covered ? 0 : 1
            enabled: !barPopup.covered

            Behavior on opacity {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.OutCubic
                }
            }

            onClicked: bar.toggleHostPanel(BarWidgets.panelOf("clock"))
        }

        // Workspaces on the island's LEFT edge, as minimal dots. Built only
        // while island mode is on (the bar's own workspace widget is dropped
        // there) from the same session backend. The strip gets exactly the space
        // between the pill's left inset and the CLOCK's left edge (minus a small
        // gap), so it can never run under the clock however wide the time text
        // is; above that width the dots clip and scroll (see IslandWorkspaces).
        Loader {
            active: Settings.dynamicIslandMode
            anchors.left: parent.left
            anchors.leftMargin: bar.islandWorkspaceInset
            anchors.verticalCenter: parent.verticalCenter
            opacity: barPopup.covered ? 0 : 1
            enabled: !barPopup.covered

            sourceComponent: Component {
                Workspaces {
                    barHeight: Settings.barHeight
                    screen: bar.screen
                    minimal: true
                    // Real slice once the clock is laid out; until then use a
                    // fraction so the strip never flashes a 1 px sliver.
                    availableWidth: islandClock.x > 0
                        ? Math.max(1, islandClock.x
                            - bar.islandWorkspaceInset
                            - Math.round(Settings.barHeight * 0.2))
                        : Math.round(Settings.islandMaxWidth * 0.26)
                }
            }

            Behavior on opacity {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.OutCubic
                }
            }
        }

        // Battery glyph on the island's right edge. Island mode drops every bar
        // widget, so this keeps the resting pill informative with a single icon
        // (no percentage). It sits on the pill, not the surface, and yields to
        // the island surface exactly like the clock. Clicking opens the same
        // power panel.
        Battery {
            visible: Settings.dynamicIslandMode
            anchors.right: parent.right
            anchors.rightMargin: Math.round(Settings.barHeight * 0.22)
            anchors.verticalCenter: parent.verticalCenter
            barHeight: Settings.barHeight
            showLabel: false
            open: bar.hostOpen && bar.hostPanel === BarWidgets.panelOf("battery")
            opacity: barPopup.covered ? 0 : 1
            enabled: !barPopup.covered

            Behavior on opacity {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.OutCubic
                }
            }

            onClicked: bar.toggleHostPanel(BarWidgets.panelOf("battery"))
        }

        // The OSD is NOT drawn here. It lives on the ISLAND surface below,
        // which is this same bar window switched to the Overlay layer while the
        // OSD is up — that is what puts volume/brightness above a fullscreen
        // window. Keeping it on this surface (rather than the pill's Top-layer
        // drawing) is what makes the OSD and a panel use one shell.
    }

    // The dynamic island, drawn INSIDE this PanelWindow. One surface, one
    // shell: it seeds at the resting pill's rect, grows to the active
    // panel/OSD/toast, and shrinks back. Its fill/border/notch outline, shadow,
    // blur region and mask are the only ones while it is up; the pill under it
    // is hidden in the same frame. See components/Island/IslandSurface.qml.
    IslandSurface {
        id: islandSurface
        anchors.fill: parent
        anchorWindow: bar
        barHeight: Settings.barHeight
    }

    // The blur rect is the pill's own rect grown by ONE pixel, with the radius
    // grown by the same amount (so the corner arcs stay concentric).
    //
    // The fill is translucent: any part of the shape the blur does not reach
    // shows the raw backdrop through it — a 1 px unblurred line along every
    // edge and a crescent at each rounded corner (most visible at the island's
    // bottom corners and along the bar's border). Region rasterizes its rounded
    // rect INWARD (pixel centres inside the shape), so an exact rect still
    // leaves that rim. One pixel outward removes it completely, and the extra
    // blur lands on the wallpaper outside the pill, where blurred-vs-sharp is
    // invisible (unlike the unblurred window content visible through the fill).
    Item {
        id: barBlurProbe
        readonly property int outset: 1
        x: barPopup.blurItem.x - outset
        y: barPopup.blurItem.y - outset
        width: barPopup.blurItem.width + outset * 2
        height: barPopup.blurItem.height + outset * 2
    }

    Region {
        id: barBlurRegion
        item: barBlurProbe
        // Concentric with the pill's corner (same arc centre, one px further).
        readonly property int baseRadius: Math.max(0, Math.round(barPopup.radius) + barBlurProbe.outset)
        radius: baseRadius
        // Notch mode squares the pill's top corners (the concave fillet IS the
        // corner). A rounded blur corner left those see-through corners showing
        // a sharp, unblurred background, which read as more opaque than the
        // rest of the island. Flatten the blur's top corners in step with
        // notchProgress (0 untouched, 1 square).
        topLeftRadius: Math.round(baseRadius * (1 - barPopup.notchProgress))
        topRightRadius: Math.round(baseRadius * (1 - barPopup.notchProgress))

        // Notched top edge (top gap 0): the widened top strip with each concave
        // fillet subtracted, so the blur follows the pill's silhouette exactly
        // instead of sticking out beside the corners as two blurred squares.
        // Child Regions take ABSOLUTE window coordinates (they are built on
        // their own and united into this one), which is what BarPopup's
        // cornerL/cornerH are relative to — the pill's top-left.
        NotchBlurCorners {
            bodyX: barPopup.blurItem.x
            bodyY: barPopup.blurItem.y
            bodyW: barPopup.blurItem.width
            overhangW: Math.max(0, -barPopup.cornerL)
            overhangH: barPopup.cornerH
        }
    }

    // Background blur behind the resting pill (ext-background-effect-v1), on
    // the SAME switch as the compositor's window blur.
    //
    // This surface owns it in every state: the normal bar pill, the resting
    // island pill, and the expanded island shell are all drawn here. While the
    // shell is up its blur region follows the ANIMATED shell (identical to the
    // pill's region at the seed) and stays until the shell lands; otherwise the
    // resting pill's region is used. Same window, so the region swap commits in
    // the same frame as the fill/shape swap — the blur never goes sharp in the
    // middle of a grow/shrink.
    BackgroundEffect.blurRegion: Settings.shellBlur
        ? (Settings.dynamicIslandMode && islandSurface.shellShown
            ? islandSurface.blurRegion : barBlurRegion)
        : null

    // Single shared popup surface for every user-toggled panel. Content and
    // anchors swap inside it (see PopupHost); OSD and Polkit keep their own
    // surfaces (different lifecycles). All three are PopupBase PanelWindows on
    // WlrLayer.Overlay (own layer, never the bar's), so they draw above
    // fullscreen windows and stay visible in the scroll overview; the bar
    // itself is only a geometry reference for their seat math.
    PopupHost {
        id: popupHost
        anchorWindow: bar
        // Bar content lives in the pill, so seat math maps against its
        // contentBase; the panel stays the geometry reference.
        anchorContentItem: barPopup.contentBase
        barHeight: Settings.barHeight
        anchorMap: {
            "media": widgetsById.media || null,
            "network": widgetsById.network || null,
            "bluetooth": widgetsById.bluetooth || null,
            "tray": widgetsById.tray || null,
            "calendar": widgetsById.clock || null,
            "launcher": null,
            "wallpapers": null,
            "notifications": widgetsById.notifications || null,
            "power": widgetsById.battery || null,
            "controlcenter": null,
            "nightlight": widgetsById.clock || null,
            "clipboard": null,
            "display": null
        }
    }

    OsdPopup {
        id: osdPopup
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        anchorItem: null
        barHeight: Settings.barHeight
    }

    // Taskbar tooltip + menu on one PopupBase surface. Bar syncs it off
    // Taskbar.menuKey/hoverKey (menu wins): a key morphs the open
    // surface in place (PopupHost-style swap), nulls close it. Closing from
    // inside (grab-clear, Esc, row click) clears menuAddr only once fully
    // hidden — the tip's snapshot outlives the fade, so close always
    // animates whole content. hoverAddr clears on mouse-leave alone, so a
    // menu close while still hovering morphs back into the tooltip.
    TaskbarTip {
        id: taskbarTip
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        barHeight: Settings.barHeight
        taskbar: bar.taskbarItem
        onCloseSettled: {
            if (bar.taskbarItem !== null && bar.taskbarItem.menuKey !== "")
                bar.taskbarItem.menuKey = "";
        }
    }

    Connections {
        target: bar.taskbarItem
        function onMenuKeyChanged() {
            taskbarTip.sync();
        }
        function onHoverKeyChanged() {
            taskbarTip.sync();
        }
    }

    // PolicyKit prompt, top-center like the launcher (anchorItem: null).
    // Daemon-driven: shell.qml opens/closes this on the focused bar.
    PolkitPanel {
        id: polkitPanel
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        anchorItem: null
        barHeight: Settings.barHeight
    }

    // Show the OSD on the monitor that owns the focused workspace only, so a
    // volume/brightness change does not light up every bar at once. In dynamic
    // island mode it is drawn by the island surface — this same bar window,
    // switched to Overlay while it is up — so it can appear above a fullscreen
    // window. The standalone surface stays shut there.
    Connections {
        target: Osd
        enabled: bar.osdOnThisOutput

        function onShown() {
            // When a toast or a panel already owns the island, fall back to the
            // standalone popup instead of dropping the volume/brightness
            // feedback.
            if (!Settings.dynamicIslandMode || !islandSurface.showOsd())
                osdPopup.open();
        }

        function onHidden() {
            if (Settings.dynamicIslandMode)
                islandSurface.hideOsd();
            osdPopup.close();
        }
    }

    // Drive the island toast from the queue head. Only the focused output shows
    // it; every other bar resolves islandToast to null and dismisses (a no-op
    // when its island is closed).
    Connections {
        target: bar
        function onIslandToastChanged() {
            if (bar.islandToast)
                islandSurface.showToast(bar.islandToast);
            else
                islandSurface.dismissToast();
        }
    }

    // Flipping dynamic island mode changes the bar surface height (full screen
    // <-> resting footprint) and which host owns panels. Close both hosts
    // first: a panel must never be left open on a surface that no longer
    // matches the bar, and the next open must not be swallowed.
    Connections {
        target: Settings
        function onDynamicIslandModeChanged() {
            popupHost.close();
            // Immediate: the surface is about to resize, so there is no shrink
            // worth animating across the reconfigure.
            islandSurface.closeImmediate();
            // The OSD changes host with the mode. Hand it over while it is
            // still within its show window — the `shown` signal already fired,
            // so it would otherwise be dropped.
            osdPopup.close();
            if (Osd.visible && bar.osdOnThisOutput) {
                if (Settings.dynamicIslandMode)
                    islandSurface.showOsd();
                else
                    osdPopup.open();
            }
            if (Panels.current !== "")
                Panels.current = "";
            // A toast that was on screen during the switch now belongs to the
            // island (the close above may have run after its own open).
            if (Settings.dynamicIslandMode && bar.islandToast)
                islandSurface.showToast(bar.islandToast);
        }
    }

    // Host state for shell.qml's routing (ids are file-private, so the raw
    // popupHost id cannot be read from outside the Bar). The island surface is
    // reported too: it is the same "a panel is open on this bar" concept.
    readonly property bool hostOpen: popupHost.isOpen || islandSurface.isOpen
    readonly property string hostPanel: islandSurface.isOpen
        ? islandSurface.activeName : popupHost.activeName

    // Island panels open inside the bar's own surface (it grows out of the
    // pill); every other panel keeps the bar-anchored popup host. Routing lives
    // HERE so shell.qml's Panels.current handling stays mode-agnostic. Both
    // hosts are closed when the mode or the panel changes, so a panel can never
    // be left open in the surface the user just switched away from.
    function openHostPanel(name: string, x: real) {
        if (Settings.dynamicIslandMode && IslandPanels.has(name)) {
            popupHost.close();
            islandSurface.openPanel(name);
            return;
        }
        islandSurface.close();
        popupHost.openPanel(name, x);
    }

    function closeHost() {
        popupHost.close();
        islandSurface.close();
    }

    // Bar-widget clicks: toggle the widget's panel in whichever host owns it.
    // Goes through the same mode-aware routing as shell.qml's IPC path, so a
    // panel added to services/IslandPanels.qml opens in the island even when it
    // is also a bar widget.
    function toggleHostPanel(name: string) {
        if (name === "")
            return;
        if (Settings.dynamicIslandMode && IslandPanels.has(name)) {
            popupHost.close();
            islandSurface.togglePanel(name);
            return;
        }
        islandSurface.close();
        popupHost.togglePanel(name);
    }

    function showPolkit() {
        if (!polkitPanel.isOpen)
            polkitPanel.open();
    }

    function hidePolkit() {
        if (polkitPanel.isOpen)
            polkitPanel.close();
    }
}
