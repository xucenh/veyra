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
    function openMenu(item, cell) {
        if (!item || !item.hasMenu || !cell || !root.host)
            return;
        root.host.suspendGrab(true);
        if (!trayMenu.open(item, cell))
            root.host.suspendGrab(false);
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
                                root.openMenu(cell.modelData, cell);
                            else
                                cell.modelData.activate();
                        } else if (mouse.button === Qt.MiddleButton) {
                            cell.modelData.secondaryActivate();
                        } else if (mouse.button === Qt.RightButton && cell.modelData.hasMenu) {
                            root.openMenu(cell.modelData, cell);
                        }
                    }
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
            if (root.host)
                root.host.suspendGrab(false);
        }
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
        if (!active)
            trayMenu.close();
        if (!active && root.host)
            root.host.suspendGrab(false);
    }
}
