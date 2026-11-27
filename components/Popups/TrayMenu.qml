import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import qs.services

// Custom right-click menu for system-tray items.
//
// Hosted in a PopupWindow (a Qt::Popup / xdg popup), not a second layer-shell
// surface. The tray menu opens from inside the shared PopupHost, and an xdg
// popup keeps keyboard focus rooted on that host: niri ungrabs every popup of
// a surface when the focused surface changes, so a separate Overlay window
// would fight the tray panel's focus. PopupWindow also gives us the same
// click-outside dismissal the native platform menu had.
Item {
    id: root

    property var trayItem: null
    property var anchorItem: null
    property var anchorWindow: null
    property bool menuOpen: false
    property bool revealed: false
    property bool closing: false

    // The popup window itself is FIXED for the whole menu session: it covers
    // the usable screen area below the bar. Everything visible (card position,
    // width, height, slide) animates inside that window. Resizing/repositioning
    // an xdg popup every frame is what caused the flicker; this mirrors the
    // fixed-surface + animated-shell model the panels use.
    property real popupWidth: 1
    property real popupHeight: 1
    property real anchorCellX: 0
    property real anchorCellY: 0
    property real anchorCellW: 0
    property real anchorCellH: 0

    property real gap: 5
    property int cardPadding: 8

    // Set by TrayPanel while the pointer is over a tray cell in the backdrop.
    property bool hoverOnTrayCell: false

    // Geometry animations are enabled only after the first reveal. Before
    // that the card must land at its final size without a transition.
    property bool animateGeometry: false

    // Single animated offset shared by the card, shadow and blur probe. The
    // blur Region follows item geometry (not transforms), so the probe's
    // y must include this property directly rather than a Translate.
    property real slideOffset: root.revealed ? 0 : -root.gap

    Behavior on slideOffset {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutCubic
        }
    }

    signal closed
    // Backdrop click in popup-local coordinates. The tray panel maps this
    // back onto its cells so clicking another icon while the menu is open
    // morphs into that menu instead of being swallowed.
    signal backgroundClicked(real x, real y, int button)
    // Same mapping for hover, so tray icons keep their hover highlight while
    // the fixed modal popup is above them.
    signal backgroundHovered(real x, real y)
    signal backgroundHoverExited()

    readonly property real menuWidth: contentLoader.item ? contentLoader.item.implicitWidth + root.cardPadding * 2 : 216
    readonly property real naturalHeight: contentLoader.item ? contentLoader.item.implicitHeight + root.cardPadding * 2 : 40
    readonly property real menuHeight: {
        const scr = root.anchorWindow && root.anchorWindow.screen ? root.anchorWindow.screen : null;
        const maxH = Math.max(120, (scr ? scr.height : 720) - 16);
        return Math.min(root.naturalHeight, maxH);
    }

    readonly property real cardX: {
        const minX = 8;
        const maxX = Math.max(minX, root.popupWidth - 8 - root.menuWidth);
        const x = root.anchorCellX + root.anchorCellW / 2 - root.menuWidth / 2;
        return Math.max(minX, Math.min(x, maxX));
    }

    readonly property real cardY: {
        const minY = 8;
        const maxY = Math.max(minY, root.popupHeight - 8 - root.menuHeight);
        let y = root.anchorCellY + root.anchorCellH + root.gap;
        if (y + root.menuHeight > root.popupHeight - 8)
            y = root.anchorCellY - root.gap - root.menuHeight;
        return Math.max(minY, Math.min(y, maxY));
    }

    function preparePopupGeometry() {
        const win = root.anchorWindow;
        const scr = win && win.screen ? win.screen : null;
        const surface = win ? win.contentItem : null;
        if (!scr || !surface)
            return false;
        const origin = surface.mapToGlobal(0, 0);
        if (!origin)
            return false;
        // Popup origin == host surface origin. Cover the rest of this output;
        // card coordinates below are surface-local and therefore popup-local.
        root.popupWidth = Math.max(1, Math.min(scr.width, scr.width - (origin.x - scr.x)));
        root.popupHeight = Math.max(1, Math.min(scr.height, scr.height - (origin.y - scr.y)));
        popup.anchor.rect = Qt.rect(0, 0, Math.round(root.popupWidth), Math.round(root.popupHeight));
        return true;
    }

    function updateAnchorCell(cell, win) {
        if (!cell || !win || !win.contentItem)
            return;
        const pos = cell.mapToItem(win.contentItem, 0, 0);
        root.anchorCellX = pos.x;
        root.anchorCellY = pos.y;
        root.anchorCellW = cell.width;
        root.anchorCellH = cell.height;
    }

    function revealMenu() {
        if (!root.menuOpen || root.closing || popup.visible)
            return;
        if (!root.anchorWindow || !contentLoader.item)
            return;
        if (!root.preparePopupGeometry())
            return;
        popup.visible = true;
        // The card is prepared at its final size/position before it maps.
        // Only after the window exists do we flip the reveal flag, so the
        // panel-style slide/fade runs from correct geometry.
        Qt.callLater(() => {
            if (!root.menuOpen || root.closing || !popup.visible)
                return;
            root.revealed = true;
            Qt.callLater(() => {
                if (root.menuOpen)
                    root.animateGeometry = true;
                if (popup.visible)
                    root.focusContent();
            });
        });
    }

    function focusContent() {
        if (contentLoader.item && typeof contentLoader.item.focusMenu === "function")
            contentLoader.item.focusMenu();
    }

    function open(item, cell) {
        if (!item || !item.hasMenu || !cell)
            return false;
        const win = cell.QsWindow && cell.QsWindow.window ? cell.QsWindow.window : null;
        if (!win)
            return false;

        closeTimer.stop();
        closeAnimTimer.stop();
        root.closing = false;
        root.trayItem = item;
        root.anchorItem = cell;
        root.anchorWindow = win;
        root.updateAnchorCell(cell, win);
        root.menuOpen = true;
        if (contentLoader.item && typeof contentLoader.item.resetMenu === "function")
            contentLoader.item.resetMenu();

        if (popup.visible) {
            // Already up: keep the fixed popup window; only the card's
            // geometry/content morphs to the new target.
            root.revealed = true;
            root.animateGeometry = true;
            root.focusContent();
        } else {
            // Wait for TrayMenuContent.ready (first children layout). This is
            // what keeps the initial height identical before and after open.
            root.revealed = false;
            root.animateGeometry = false;
        }
        return true;
    }

    function closeSoon() {
        if (root.menuOpen && !root.closing)
            closeTimer.restart();
    }

    function requestClose() {
        if (!root.menuOpen || root.closing)
            return;
        closeTimer.stop();
        if (!popup.visible) {
            root.finishClose();
            return;
        }
        root.closing = true;
        root.revealed = false;
        closeAnimTimer.interval = Settings.animationsEnabled ? 300 : 0;
        closeAnimTimer.restart();
    }

    function finishClose() {
        closeTimer.stop();
        closeAnimTimer.stop();
        if (!root.menuOpen)
            return;
        root.menuOpen = false;
        popup.visible = false;
        root.closing = false;
        root.revealed = false;
        root.animateGeometry = false;
        root.trayItem = null;
        root.anchorItem = null;
        root.anchorWindow = null;
        root.closed();
    }

    // Immediate close for host teardown / item removal; Esc and item actions
    // use the animated requestClose() path instead.
    function close() {
        closeTimer.stop();
        closeAnimTimer.stop();
        if (root.menuOpen)
            root.finishClose();
    }

    Timer {
        id: closeTimer
        interval: 80
        repeat: false
        onTriggered: root.requestClose()
    }

    Timer {
        id: closeAnimTimer
        interval: 300
        repeat: false
        onTriggered: root.finishClose()
    }

    PopupWindow {
        id: popup

        color: "transparent"
        visible: false
        grabFocus: true
        anchor.window: root.anchorWindow
        // The popup window is manually placed once, covering the output area
        // below the host surface. Never let the positioner move/resize it
        // during a card animation.
        anchor.adjustment: PopupAdjustment.None
        anchor.onAnchoring: popup.anchor.rect = Qt.rect(0, 0, Math.round(root.popupWidth), Math.round(root.popupHeight))
        implicitWidth: Math.max(1, root.popupWidth)
        implicitHeight: Math.max(1, root.popupHeight)

        BackgroundEffect.blurRegion: (Settings.shellBlur && popup.visible && root.revealed)
            ? blurRegion : null

        onVisibleChanged: {
            if (popup.visible) {
                Qt.callLater(() => {
                    if (popup.visible)
                        root.focusContent();
                });
            } else if (root.menuOpen) {
                // Dismissed by the compositor / click outside. The window is
                // already gone, so finish immediately instead of animating.
                root.finishClose();
            }
        }

        // The whole popup is a modal backdrop. Only the card is real content;
        // clicks anywhere else inside this fixed window dismiss the menu.
        MouseArea {
            id: backdrop
            anchors.fill: parent
            z: -1
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            cursorShape: root.hoverOnTrayCell ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: mouse => root.backgroundClicked(mouse.x, mouse.y, mouse.button)
            onEntered: root.backgroundHovered(mouseX, mouseY)
            onPositionChanged: root.backgroundHovered(mouseX, mouseY)
            onExited: root.backgroundHoverExited()
        }

        RectangularShadow {
            x: card.x
            y: card.y
            width: card.width
            height: card.height
            radius: card.radius
            blur: Settings.shadowSoftness
            spread: Settings.shadowSpread
            offset: Qt.vector2d(Settings.shadowOffsetX, Settings.shadowOffsetY)
            color: Qt.rgba(0, 0, 0, 0.4)
            opacity: card.opacity
            visible: Settings.shadowsEnabled && popup.visible

            transform: Translate {
                y: root.slideOffset
            }
        }

        Rectangle {
            id: card

            x: root.cardX
            y: root.cardY
            width: root.menuWidth
            height: root.menuHeight
            radius: Radii.fixed(20)
            color: Settings.surface(Colors.surface_container_high)
            border.width: Settings.border
            border.color: Settings.borderColor
            clip: true
            opacity: root.revealed ? 1 : 0

            // Card geometry is the ONLY animated size/position. The popup
            // window stays fixed, which is what removes the xdg-popup
            // reconfigure flicker during submenu changes.
            Behavior on x {
                enabled: root.animateGeometry && Settings.animationsEnabled
                NumberAnimation {
                    duration: 260
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on y {
                enabled: root.animateGeometry && Settings.animationsEnabled
                NumberAnimation {
                    duration: 260
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on width {
                enabled: root.animateGeometry && Settings.animationsEnabled
                NumberAnimation {
                    duration: 260
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on height {
                enabled: root.animateGeometry && Settings.animationsEnabled
                NumberAnimation {
                    duration: 260
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on opacity {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 300
                    easing.type: Easing.OutCubic
                }
            }

            // Same opening motion as PopupBase: fade in while sliding down
            // from the bar gap. No scale here; the menu's internal views do
            // the scale/morph during a level swap.
            transform: Translate {
                y: root.slideOffset
            }

            // Swallow clicks on the card's padding/background. Declared first
            // so every row above it still receives its own clicks.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            }

            Loader {
                id: contentLoader
                anchors.fill: parent
                anchors.margins: root.cardPadding
                active: root.menuOpen
                enabled: !root.closing
                source: "TrayMenuContent.qml"

                onLoaded: {
                    // Do not rely on Loader's implicit parenting for size:
                    // bind the content to the loader's inner rect so the card
                    // padding is always respected.
                    item.width = Qt.binding(() => contentLoader.width);
                    item.height = Qt.binding(() => contentLoader.height);
                    item.closeRequested.connect(() => root.requestClose());
                    item.actionTriggered.connect(() => root.closeSoon());
                    item.ready.connect(() => root.revealMenu());
                    item.trayItem = Qt.binding(() => root.trayItem);
                }
            }
        }

        Item {
            id: blurProbe
            // One px OUTSIDE the card, radius grown with it: the card fill is
            // translucent and Region rasterizes its rounded rect inward, so an
            // inset (or even exact) rect leaves a rim of unblurred backdrop
            // along the border and at the corners. The extra blur on the
            // wallpaper outside the card is invisible.
            readonly property int outset: 1
            x: card.x - outset
            y: card.y + root.slideOffset - outset
            width: card.width + outset * 2
            height: card.height + outset * 2
        }

        Region {
            id: blurRegion
            item: blurProbe
            radius: Math.max(0, Math.round(card.radius) + blurProbe.outset)
        }
    }
}
