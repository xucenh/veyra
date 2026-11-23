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

    // Fixed once, never resized: barMax + the LARGEST possible floating top gap
    // + the shadow frame below the pill, so even dragging the top-gap slider
    // fully up/down never reconfigures the layer surface. The pill eases inside
    // it (see BarPopup), so floating/sticky and bar-height changes never resize
    // it either. Keep the 40 in sync with BarPopup.elevationMargin.
    implicitHeight: Settings.barMax + Settings.barTopGapMax + 40
    // The pill itself draws the bar (BarPopup below). The surface stays
    // transparent; `mask` keeps everything outside the pill click-through.
    color: "transparent"
    // Render above normal windows (default Top layer) but below fullscreen
    // ones — the bar hides under fullscreen by design. Top layer surfaces are
    // still drawn at full scale by the scroll overview (it skips xdg-popups,
    // which is why the pill lives here and not in a PopupWindow), so the bar
    // stays visible there too.
    aboveWindows: true
    // Stable layer namespace, matched by niri's shell-blur layer rule (see
    // qsnative look.rs: xray false for the bar + every panel).
    WlrLayershell.namespace: "quickshell-bar"
    // Reserve exactly the visible resting bar: the surface is taller (shadow
    // frame), so implicitHeight would over-reserve. A floating pill's top gap is
    // INSIDE the reservation (windows must start below the pill's bottom edge,
    // otherwise a gapless niri layout puts the window's top row under the pill).
    // This only changes when a toggle flips — the pill itself still eases inside
    // the fixed surface, so the layer surface is never resized.
    //
    // Island mode shrinks the pill HORIZONTALLY only; its bottom edge is still
    // barHeight + top gap, so the reservation is unchanged and tiled windows
    // keep their position. NEVER feed the expanded/animated island geometry into
    // this value: exclusiveZone is what moves windows, and the island is meant
    // to grow OVER them, not push them down. Stacking is free — this surface is
    // Top-layer (`aboveWindows`), so a grown island already draws above normal
    // windows while their layout stays below the resting bar bottom.
    exclusiveZone: Settings.barHeight
        + ((Settings.barFloating || Settings.dynamicIslandMode) ? Settings.barTopGap : 0)

    // Limit input to the pill so the transparent shadow frame is
    // click-through.
    mask: Region {
        item: barPopup.contentBase
    }

    // Output name of this bar's screen (Hyprland monitor name / niri output),
    // resolved through the session backend so no compositor module is imported
    // here. Used to keep the OSD (and other focus-following UI) on the focused
    // output's bar only.
    readonly property string monitorName: Session.ops ? Session.ops.outputNameFor(screen) : ""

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
    readonly property var widgetsById: Object.assign({}, zoneLeft.widgetMap,
        zoneCenter.widgetMap, zoneRight.widgetMap)

    readonly property var taskbarItem: bar.widgetsById.taskbar || null

    readonly property bool holdActive: Session.isNiri && bar.monitorName !== ""
        && Session.focusedOutputName === bar.monitorName
        && (Panels.anyOpen || Polkit.active
            || (bar.taskbarItem !== null && bar.taskbarItem.menuKey !== ""))

    // The bar pill, drawn directly in this panel surface (NOT a PopupWindow:
    // the overview skips xdg-popups, so a popup pill vanished there). Hosts
    // all bar content; its geometry is panel-local, which is what PopupBase
    // seat math maps against via `contentBase`.
    BarPopup {
        id: barPopup
        anchors.fill: parent
        barHeight: Settings.barHeight
        panelWidth: bar.width
        // The island host draws the same rect/colour from its own surface while
        // it is on screen; the pill steps aside so the fill is not composited
        // twice (and its blur is dropped below).
        covered: islandHost.covered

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
            onActivated: (id) => bar.toggleHostPanel(BarWidgets.panelOf(id))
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
            onActivated: (id) => bar.toggleHostPanel(BarWidgets.panelOf(id))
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
            onActivated: (id) => bar.toggleHostPanel(BarWidgets.panelOf(id))
        }

        // The island pill is empty (its zones list everything out) except for
        // the clock, which sits dead center as the single resting glyph.
        Clock {
            visible: Settings.dynamicIslandMode
            anchors.centerIn: parent
            barHeight: Settings.barHeight
            // Fades back in as the island panel finishes collapsing into the
            // pill; the pill itself appears with the shrinking shell, so only
            // the clock needs to ease in.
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
    }

    // Quickshell's Region builds integer rectangles and rounds an item by up
    // to a pixel PAST its geometry (mapToScene truncation + ceil size), which
    // showed as a stair-stepped halo just outside the pill's anti-aliased
    // edge. Inset by 2 px and shrink the radius by the same amount: the hard
    // blur edge (and its coarsely rounded corners) sits under the fill.
    Item {
        id: barBlurProbe
        readonly property int inset: 2
        x: barPopup.blurItem.x + inset
        y: barPopup.blurItem.y + inset
        width: Math.max(0, barPopup.blurItem.width - inset * 2)
        height: Math.max(0, barPopup.blurItem.height - inset * 2)
    }

    Region {
        id: barBlurRegion
        item: barBlurProbe
        // Concentric with the pill's corner (same arc centre), 2 px inward.
        radius: Math.max(0, Math.round(barPopup.radius) - barBlurProbe.inset)
    }

    // Background blur behind the pill (ext-background-effect-v1). ONE switch
    // with the compositor's window blur (Settings.blurEnabled); the region is
    // the pill, never the shadow frame, so the transparent margin stays clean.
    BackgroundEffect.blurRegion: (Settings.shellBlur && !islandHost.covered)
        ? barBlurRegion : null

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
    // volume/brightness change does not light up every bar at once.
    Connections {
        target: Osd
        enabled: bar.monitorName !== "" && Session.focusedOutputName === bar.monitorName

        function onShown() {
            osdPopup.open();
        }

        function onHidden() {
            osdPopup.close();
        }
    }

    // Dynamic island panels (services/IslandPanels.qml) get their own surface
    // that grows out of the bar's pill instead of sliding down from the bar
    // bottom. It is Overlay-layer with exclusiveZone 0, so it draws over
    // windows without ever moving them. Instantiated unconditionally: it maps
    // lazily on first open (PopupBase.armed), so a non-island session pays
    // nothing but one idle object.
    IslandHost {
        id: islandHost
        anchorWindow: bar
        anchorContentItem: barPopup.contentBase
        barHeight: Settings.barHeight
    }

    // The island panel paints the same rect and color as the pill, from another
    // surface (see BarPopup.covered).

    // The pill and the panel host only agree on geometry while the mode holds:
    // flipping dynamic island mode must not leave a panel open on a surface
    // that no longer matches the bar (or swallow the next open). Closing both
    // hosts is the cheapest correct answer.
    Connections {
        target: Settings
        function onDynamicIslandModeChanged() {
            popupHost.close();
            islandHost.close();
            if (Panels.current !== "")
                Panels.current = "";
        }
    }

    // Host state for shell.qml's routing (ids are file-private, so the raw
    // popupHost id cannot be read from outside the Bar). The island host is
    // reported too: it is the same "a panel is open on this bar" concept, just
    // a different motion and surface.
    readonly property bool hostOpen: popupHost.isOpen || islandHost.isOpen
    readonly property string hostPanel: islandHost.isOpen
        ? islandHost.activeName : popupHost.activeName

    // Island panels open in their own host (it grows out of the pill), every
    // other panel keeps the bar-anchored popup host. Routing lives HERE so
    // shell.qml's Panels.current handling stays mode-agnostic.
    // Entry points for shell.qml's Panels.current routing: open (or swap to)
    // a panel on this bar, or close the host. Both hosts are closed when the
    // mode or the panel changes, so a panel can never be left open in the
    // surface the user just switched away from.
    function openHostPanel(name: string, x: real) {
        if (Settings.dynamicIslandMode && IslandPanels.has(name)) {
            popupHost.close();
            islandHost.openPanel(name);
            return;
        }
        islandHost.close();
        popupHost.openPanel(name, x);
    }

    function closeHost() {
        popupHost.close();
        islandHost.close();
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
            islandHost.togglePanel(name);
            return;
        }
        islandHost.close();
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
