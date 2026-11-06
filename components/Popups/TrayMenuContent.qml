import QtQuick
import Quickshell
import qs.services

// Custom DBusMenu renderer for the system tray. DMS's TrayMenuContent is the
// reference: submenus are pushed on a small stack and shown IN PLACE with a
// Back row, never as cascading xdg popups. The stack also keeps exactly one
// QsMenuOpener alive per level, so opening/closing a submenu sends the
// expected DBusMenu opened/closed events and releases children when popped.
Item {
    id: root

    property var trayItem: null

    signal closeRequested()
    signal actionTriggered()

    readonly property var menuHandle: root.trayItem ? root.trayItem.menu : null

    property var stack: []

    readonly property var topEntry: root.stack.length > 0 ? root.stack[root.stack.length - 1] : null
    readonly property bool atRoot: root.stack.length === 0
    readonly property var currentModel: root.atRoot ? rootOpener.children : subOpener.children

    readonly property int rowHeight: 34
    readonly property int textSize: Math.round(13 * Settings.fontScale)
    readonly property int iconSize: 16
    readonly property int hPadding: 12
    readonly property int gap: 8

    readonly property var entries: root.currentModel ? root.currentModel.values : []

    readonly property bool hasCheckable: {
        const list = root.entries;
        for (let i = 0; i < list.length; i++) {
            const entry = list[i];
            if (entry && !entry.isSeparator && entry.buttonType !== QsMenuButtonType.None)
                return true;
        }
        return false;
    }
    readonly property bool hasIcons: {
        const list = root.entries;
        for (let i = 0; i < list.length; i++) {
            const entry = list[i];
            if (entry && !entry.isSeparator && (entry.icon || "") !== "")
                return true;
        }
        return false;
    }
    readonly property bool hasChildren: {
        const list = root.entries;
        for (let i = 0; i < list.length; i++) {
            const entry = list[i];
            if (entry && !entry.isSeparator && entry.hasChildren === true)
                return true;
        }
        return false;
    }
    readonly property string longestText: {
        const list = root.entries;
        let longest = "";
        for (let i = 0; i < list.length; i++) {
            const entry = list[i];
            if (!entry || entry.isSeparator)
                continue;
            const text = String(entry.text || "").replace(/[\n\r\t]+/g, " ");
            if (text.length > longest.length)
                longest = text;
        }
        return longest;
    }

    // Width is measured from the longest label so short menus stay compact
    // and long ones grow without becoming a full-screen list. The card adds
    // its own padding around this item.
    readonly property real measuredWidth: {
        const extras = (root.hasCheckable ? root.iconSize + root.gap : 0)
            + (root.hasIcons ? root.iconSize + root.gap : 0)
            + (root.hasChildren ? root.iconSize + root.gap : 0);
        return root.hPadding * 2 + textMetrics.advanceWidth + extras;
    }

    implicitWidth: Math.max(200, Math.min(340, root.measuredWidth))
    // Natural height; the host clamps it to the screen and the Flickable
    // below scrolls the overflow. Keep this independent from `height` so the
    // host can use implicitHeight to size the popup without a binding loop.
    implicitHeight: Math.max(40, menuColumn.implicitHeight)

    width: parent ? parent.width : implicitWidth
    height: parent ? parent.height : implicitHeight

    focus: true

    function focusMenu() {
        root.forceActiveFocus();
    }

    function resetMenu() {
        root.stack = [];
    }

    function showSubMenu(entry) {
        if (!entry || !entry.hasChildren)
            return;
        // Some clients (notably older libdbusmenu users) only populate the
        // submenu after AboutToShow. Refresh before displaying it; this is the
        // custom-menu replacement for DMS's native-menu hydration anchor.
        if (typeof entry.updateLayout === "function")
            entry.updateLayout();
        root.stack = root.stack.concat([entry]);
    }

    function goBack() {
        if (root.stack.length === 0)
            return;
        root.stack = root.stack.slice(0, -1);
    }

    function activate(entry) {
        if (!entry || entry.isSeparator || entry.enabled === false)
            return;
        if (entry.hasChildren) {
            root.showSubMenu(entry);
            return;
        }
        if (typeof entry.triggered === "function")
            entry.triggered();
        root.actionTriggered();
    }

    onTrayItemChanged: {
        root.stack = [];
    }

    onMenuHandleChanged: {
        root.stack = [];
    }

    onStackChanged: {
        // A wider submenu can overflow to the right; the host repositions the
        // popup after the size change. Start each level at its first row.
        Qt.callLater(() => {
            if (flickable)
                flickable.contentY = 0;
        });
    }

    TextMetrics {
        id: textMetrics
        text: root.longestText
        font.family: Fonts.regular
        font.pixelSize: root.textSize
    }

    // Root handle. Binding only while the menu content exists keeps the
    // DBusMenu tree loaded only while the popup is open; destroying this
    // opener (the host unloads the content on close) unrefs it and lets
    // Quickshell drop the tree.
    QsMenuOpener {
        id: rootOpener
        menu: root.menuHandle
    }

    // Submenu handle. A QsMenuEntry is itself a QsMenuHandle, so binding it
    // here opens that level (AboutToShow/opened) and clearing it on Back sends
    // the matching closed event.
    QsMenuOpener {
        id: subOpener
        menu: root.topEntry
    }

    Keys.onEscapePressed: {
        if (root.stack.length > 0)
            root.goBack();
        else
            root.closeRequested();
    }

    Keys.onLeftPressed: event => {
        if (root.stack.length > 0) {
            root.goBack();
            event.accepted = true;
        }
    }

    Flickable {
        id: flickable
        anchors.fill: parent
        contentWidth: width
        contentHeight: menuColumn.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        interactive: contentHeight > height

        Column {
            id: menuColumn
            width: flickable.width
            spacing: 2

            Item {
                width: menuColumn.width
                height: root.rowHeight
                visible: root.stack.length > 0

                Rectangle {
                    anchors.fill: parent
                    radius: Radii.pill(height)
                    color: backMouse.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent"
                }

                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: root.hPadding
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: root.gap

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\u{f0141}"
                        color: Colors.on_surface
                        font.family: Fonts.icons
                        font.pixelSize: 14
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Back"
                        color: Colors.on_surface
                        font.family: Fonts.regular
                        font.pixelSize: root.textSize
                    }
                }

                MouseArea {
                    id: backMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.goBack()
                }
            }

            Rectangle {
                width: Math.max(0, menuColumn.width - root.hPadding * 2)
                x: root.hPadding
                height: 1
                visible: root.stack.length > 0
                color: Settings.innerSurface(Colors.surface_container_high)
            }

            Repeater {
                model: root.currentModel

                delegate: TrayMenuItem {
                    required property var modelData

                    width: menuColumn.width
                    entry: modelData
                    rowHeight: root.rowHeight
                    textSize: root.textSize
                    iconSize: root.iconSize
                    hPadding: root.hPadding
                    gap: root.gap
                    onActivated: root.activate(modelData)
                }
            }
        }
    }
}
