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

    // Transparent frame around the visible card, large enough for the shadow
    // and blur. The popup's input region covers this frame; the backdrop
    // MouseArea turns clicks there into close, while the card's own sink
    // prevents clicks on empty card padding from dismissing.
    property real shadowMargin: 16
    property real gap: 5
    property int cardPadding: 8

    signal closed()

    readonly property real menuWidth: contentLoader.item ? contentLoader.item.implicitWidth + root.cardPadding * 2 : 216
    readonly property real naturalHeight: contentLoader.item ? contentLoader.item.implicitHeight + root.cardPadding * 2 : 40
    readonly property real menuHeight: {
        const scr = root.anchorWindow && root.anchorWindow.screen ? root.anchorWindow.screen : null;
        const maxH = Math.max(120, (scr ? scr.height : 720) - 24 - root.shadowMargin * 2);
        return Math.min(root.naturalHeight, maxH);
    }

    function updateAnchorRect() {
        if (!root.anchorItem || !root.anchorWindow)
            return;
        const surface = root.anchorWindow.contentItem;
        if (!surface)
            return;
        const pos = root.anchorItem.mapToItem(surface, 0, 0);
        const popupW = root.menuWidth + root.shadowMargin * 2;
        const popupH = root.menuHeight + root.shadowMargin * 2;
        // The visible card's top edge is `gap` below the icon. The popup
        // frame starts a shadowMargin above that, so the card (not the
        // transparent frame) owns the visual gap.
        const x = pos.x + root.anchorItem.width / 2 - popupW / 2;
        const y = pos.y + root.anchorItem.height + root.gap - root.shadowMargin;
        popup.anchor.rect = Qt.rect(Math.round(x), Math.round(y), Math.round(popupW), Math.round(popupH));
    }

    function showPopup() {
        if (!root.menuOpen || !root.anchorWindow || !contentLoader.item)
            return;
        root.updateAnchorRect();
        popup.visible = true;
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
        root.trayItem = item;
        root.anchorItem = cell;
        root.anchorWindow = win;
        root.menuOpen = true;
        if (contentLoader.item && typeof contentLoader.item.resetMenu === "function")
            contentLoader.item.resetMenu();
        // Let the content materialize and measure before mapping; the first
        // width/height pass also feeds the anchor rect.
        Qt.callLater(() => {
            if (root.menuOpen)
                root.showPopup();
        });
        return true;
    }

    function closeSoon() {
        if (root.menuOpen)
            closeTimer.restart();
    }

    function close() {
        closeTimer.stop();
        if (!root.menuOpen)
            return;
        root.menuOpen = false;
        popup.visible = false;
        root.trayItem = null;
        root.anchorItem = null;
        root.anchorWindow = null;
        root.closed();
    }

    onMenuWidthChanged: root.updateAnchorRect()
    onMenuHeightChanged: root.updateAnchorRect()

    Timer {
        id: closeTimer
        interval: 80
        repeat: false
        onTriggered: root.close()
    }

    PopupWindow {
        id: popup

        color: "transparent"
        visible: false
        grabFocus: true
        anchor.window: root.anchorWindow
        anchor.adjustment: PopupAdjustment.Flip | PopupAdjustment.Slide
        anchor.onAnchoring: root.updateAnchorRect()
        width: Math.max(1, root.menuWidth + root.shadowMargin * 2)
        height: Math.max(1, root.menuHeight + root.shadowMargin * 2)

        BackgroundEffect.blurRegion: (Settings.shellBlur && popup.visible) ? blurRegion : null

        onVisibleChanged: {
            if (popup.visible) {
                Qt.callLater(() => {
                    if (popup.visible)
                        root.focusContent();
                });
            } else if (root.menuOpen) {
                // Dismissed by the compositor / click outside. Route through
                // close() so the host can release its suspended grab.
                root.close();
            }
        }

        // Clicks in the transparent frame (shadow margin) dismiss. The card
        // is declared later and covers its own area, with a sink below its
        // children so empty card space does not fall through to this.
        MouseArea {
            anchors.fill: parent
            z: -1
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            onClicked: root.close()
        }

        RectangularShadow {
            x: card.x
            y: card.y
            width: card.width
            height: card.height
            radius: card.radius
            blur: 14
            spread: 0
            offset: Qt.vector2d(0, 0)
            color: Qt.rgba(0, 0, 0, 0.4)
            opacity: card.opacity
            visible: Settings.shadowsEnabled && popup.visible
        }

        Rectangle {
            id: card

            x: root.shadowMargin
            y: root.shadowMargin
            width: root.menuWidth
            height: root.menuHeight
            radius: Radii.fixed(20)
            color: Settings.surface(Colors.surface_container_high)
            border.width: Settings.border
            border.color: Settings.borderColor
            clip: true
            opacity: popup.visible ? 1 : 0

            Behavior on opacity {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 140
                    easing.type: Easing.OutCubic
                }
            }

            transform: Scale {
                origin.x: card.width / 2
                origin.y: 0
                xScale: popup.visible ? 1 : 0.96
                yScale: xScale

                Behavior on xScale {
                    enabled: Settings.animationsEnabled
                    NumberAnimation {
                        duration: 140
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on yScale {
                    enabled: Settings.animationsEnabled
                    NumberAnimation {
                        duration: 140
                        easing.type: Easing.OutCubic
                    }
                }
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
                source: "TrayMenuContent.qml"

                onLoaded: {
                    // Do not rely on Loader's implicit parenting for size:
                    // bind the content to the loader's inner rect so the card
                    // padding is always respected.
                    item.width = Qt.binding(() => contentLoader.width);
                    item.height = Qt.binding(() => contentLoader.height);
                    item.trayItem = Qt.binding(() => root.trayItem);
                    item.closeRequested.connect(() => root.close());
                    item.actionTriggered.connect(() => root.closeSoon());
                    if (root.menuOpen)
                        Qt.callLater(() => {
                            if (root.menuOpen)
                                root.showPopup();
                        });
                }
            }
        }

        Item {
            id: blurProbe
            x: card.x + 2
            y: card.y + 2
            width: Math.max(0, card.width - 4)
            height: Math.max(0, card.height - 4)
        }

        Region {
            id: blurRegion
            item: blurProbe
            radius: Math.max(0, Math.round(card.radius) - 2)
        }
    }
}
