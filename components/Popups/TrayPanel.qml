import QtQuick
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import qs.services

// Host content inside PopupHost (not a window): the focus grab belongs to
// the host and is suspended while a tray menu is open; see PopupHost.
// Right-click menus are our own QML renderer (TrayMenu/TrayMenuContent), not
// a native platform menu. The popup stays a child of this host's surface so
// niri keeps the host as its keyboard-focus root.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    // Delegate currently under the pointer through the menu backdrop. The
    // real MouseArea cannot see hover while the fixed popup is above us.
    property var menuHoveredCell: null

    readonly property int maxColumns: 4
    readonly property int padding: 12
    readonly property int iconSize: Math.round(barHeight * 0.62 / 1.5)
    readonly property int cellSize: iconSize + Math.round(barHeight * 0.5)
    readonly property int cellGap: 4

    readonly property int count: SystemTray.items.values.length
    readonly property int columns: Math.min(maxColumns, Math.max(count, 1))
    readonly property int rows: Math.ceil(count / columns)

    property real contentWidth: columns * cellSize + (columns - 1) * cellGap + padding * 2
    property real contentHeight: Math.max(rows, 1) * cellSize + (Math.max(rows, 1) - 1) * cellGap + padding * 2

    // Kept open while a tray menu is showing so the menu's focus steal doesn't
    // clear the Hyprland grab. On niri and dwl this is a no-op by design: their
    // keyboard focus stays on this surface (see PopupBase.layerKeyboardHeld)
    // because any focus change there ungrabs every popup of the surface (niri)
    // or strands the keyboard once the child popup closes (dwl).
    function openMenu(item, cell) {
        if (!item || !item.hasMenu || !cell || !root.host)
            return;
        root.host.suspendGrab(true);
        if (!trayMenu.open(item, cell))
            root.host.suspendGrab(false);
    }

    // The menu popup is a fixed, modal backdrop that sits above this panel.
    // Map a click in popup/surface coordinates back onto the tray cells, so
    // right-clicking another icon while the menu is open morphs to that menu
    // instead of being swallowed by the backdrop.
    function cellAtWindowPoint(x, y) {
        if (!root.host || !root.host.contentItem)
            return null;
        const surface = root.host.contentItem;
        const children = grid.children;
        for (let i = 0; i < children.length; i++) {
            const cell = children[i];
            if (!cell || !cell.modelData || !cell.visible)
                continue;
            const pos = cell.mapToItem(surface, 0, 0);
            if (x >= pos.x && x < pos.x + cell.width
                    && y >= pos.y && y < pos.y + cell.height)
                return cell;
        }
        return null;
    }

    function handleTrayClick(item, cell, button) {
        if (!item)
            return;

        if (button === Qt.LeftButton) {
            if (item.onlyMenu && item.hasMenu) {
                if (trayMenu.trayItem === item)
                    trayMenu.requestClose();
                else
                    root.openMenu(item, cell);
            } else {
                item.activate();
                trayMenu.requestClose();
            }
        } else if (button === Qt.MiddleButton) {
            item.secondaryActivate();
            trayMenu.requestClose();
        } else if (button === Qt.RightButton) {
            if (item.hasMenu) {
                if (trayMenu.trayItem === item)
                    trayMenu.requestClose();
                else
                    root.openMenu(item, cell);
            } else {
                trayMenu.requestClose();
            }
        }
    }

    function handleBackgroundClick(x, y, button) {
        const cell = root.cellAtWindowPoint(x, y);
        if (cell)
            root.handleTrayClick(cell.modelData, cell, button);
        else
            trayMenu.requestClose();
    }

    function handleBackgroundHover(x, y) {
        const cell = root.cellAtWindowPoint(x, y);
        root.menuHoveredCell = cell;
        trayMenu.hoverOnTrayCell = cell !== null;
    }

    function handleBackgroundHoverExit() {
        root.menuHoveredCell = null;
        trayMenu.hoverOnTrayCell = false;
    }

    function focusFirst() {
    }

    // Focus holder (no input field here): gives the window a focus target
    // so Esc reaches us and closes the host.
    Item {
        width: parent.width
        height: 0
        focus: root.active
        Keys.onEscapePressed: root.host.dismiss()
    }

    Grid {
        id: grid
        anchors.fill: parent
        anchors.margins: root.padding
        columns: root.columns
        rowSpacing: root.cellGap
        columnSpacing: root.cellGap

        Repeater {
            model: root.active ? SystemTray.items : null

            delegate: Item {
                id: cell
                required property var modelData

                width: root.cellSize
                height: root.cellSize

                Rectangle {
                    anchors.fill: parent
                    radius: Radii.pill(height)
                    color: (cellHover.containsMouse || root.menuHoveredCell === cell)
                        ? Settings.innerSurface(Colors.surface_container_high)
                        : "transparent"
                }

                IconImage {
                    anchors.centerIn: parent
                    implicitSize: root.iconSize
                    source: cell.modelData.icon
                    smooth: true
                }

                // NeedsAttention badge.
                Rectangle {
                    visible: cell.modelData.status === Status.NeedsAttention
                    width: Math.round(root.barHeight * 0.13)
                    height: width
                    radius: Radii.pill(width)
                    color: Colors.error
                    anchors.right: parent.right
                    anchors.rightMargin: 4
                    anchors.top: parent.top
                    anchors.topMargin: 4
                }

                MouseArea {
                    id: cellHover
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    cursorShape: Qt.PointingHandCursor

                    onClicked: mouse => root.handleTrayClick(cell.modelData, cell, mouse.button)
                }
            }
        }
    }

    // ONE custom menu per tray panel. It is a PopupWindow inside the host
    // surface (see TrayMenu), anchored to whichever cell was clicked, so a
    // menu open never adds a second layer-shell focus surface.
    TrayMenu {
        id: trayMenu
        onClosed: {
            root.handleBackgroundHoverExit();
            if (root.host)
                root.host.suspendGrab(false);
        }
        onBackgroundClicked: (x, y, button) => root.handleBackgroundClick(x, y, button)
        onBackgroundHovered: (x, y) => root.handleBackgroundHover(x, y)
        onBackgroundHoverExited: root.handleBackgroundHoverExit()
    }

    // The menu holds a live SystemTrayItem + its QsMenuHandle. If the item
    // vanishes while the menu is up, close before the handle is torn down.
    Connections {
        target: SystemTray.items

        function onObjectRemovedPost(object) {
            if (trayMenu.trayItem === object)
                trayMenu.close();
        }
    }

    Text {
        anchors.centerIn: parent
        visible: root.count === 0
        text: "no tray icons"
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
    }

    onActiveChanged: {
        if (!active) {
            root.handleBackgroundHoverExit();
            trayMenu.close();
        }
        if (!active && root.host)
            root.host.suspendGrab(false);
    }
}
