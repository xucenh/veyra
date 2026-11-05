import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import qs.services

// Host content inside PopupHost (not a window): the focus grab belongs to
// the host and is suspended while a tray menu is open; see PopupHost.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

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
    // clear the Hyprland grab. On niri this is a no-op by design: its keyboard
    // focus stays on this surface (see PopupBase.niriKeyboardHeld) because any
    // focus change there ungrabs every popup of the surface.
    property var currentMenuAnchor: null
    property bool menuOpen: false

    function openMenu(anchor) {
        if (currentMenuAnchor && currentMenuAnchor !== anchor)
            currentMenuAnchor.close();
        currentMenuAnchor = anchor;
        menuOpen = true;
        root.host.suspendGrab(true);
        anchor.open();
    }

    function focusFirst() {
    }

    // Focus holder (no input field here): gives the window a focus target
    // so Esc reaches us and closes the host.
    Item {
        width: parent.width
        height: 0
        focus: root.active
        Keys.onEscapePressed: root.host.close()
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
                    color: cellHover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent"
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

                    onClicked: mouse => {
                        if (mouse.button === Qt.LeftButton) {
                            if (cell.modelData.onlyMenu && cell.modelData.hasMenu)
                                root.openMenu(menuAnchor);
                            else
                                cell.modelData.activate();
                        } else if (mouse.button === Qt.MiddleButton) {
                            cell.modelData.secondaryActivate();
                        } else if (mouse.button === Qt.RightButton && cell.modelData.hasMenu) {
                            root.openMenu(menuAnchor);
                        }
                    }
                }

                QsMenuAnchor {
                    id: menuAnchor
                    menu: cell.modelData.menu
                    anchor.window: cell.QsWindow.window
                    anchor.adjustment: PopupAdjustment.Flip
                    anchor.onAnchoring: {
                        const win = cell.QsWindow.window;
                        menuAnchor.anchor.rect = win.contentItem.mapFromItem(
                            cell, 0, cell.height, cell.width, cell.height);
                    }
                    onClosed: {
                        if (root.currentMenuAnchor === menuAnchor) {
                            root.currentMenuAnchor = null;
                            root.menuOpen = false;
                        }
                        root.host.suspendGrab(false);
                    }
                }
            }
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
        if (!active && root.currentMenuAnchor) {
            root.currentMenuAnchor.close();
            root.currentMenuAnchor = null;
            root.menuOpen = false;
        }
        if (!active)
            root.host.suspendGrab(false);
    }
}
