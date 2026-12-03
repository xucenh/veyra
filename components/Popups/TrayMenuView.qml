import QtQuick
import Quickshell
import qs.services
import qs.components.Networking

// One logical level of the tray menu (root, or one submenu). The parent
// TrayMenuContent keeps two of these alive during a transition so the outgoing
// rows stay rendered while they fade/scale away and the incoming rows animate
// in. Each view owns its own QsMenuOpener, which is what keeps that level's
// DBusMenu handle refed for the whole crossfade.
Item {
    id: root

    property var menuHandle: null
    property bool showBack: false

    signal actionTriggered()
    signal subMenuRequested(var entry)
    signal backRequested()
    signal loaded()

    readonly property int rowHeight: 34
    readonly property int textSize: Math.round(13 * Settings.fontScale)
    readonly property int iconSize: 16
    readonly property int hPadding: 12
    readonly property int gap: 8

    readonly property var model: opener.children
    readonly property var entries: root.model ? root.model.values : []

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
    readonly property real measuredWidth: {
        const extras = (root.hasCheckable ? root.iconSize + root.gap : 0)
            + (root.hasIcons ? root.iconSize + root.gap : 0)
            + (root.hasChildren ? root.iconSize + root.gap : 0);
        return root.hPadding * 2 + textMetrics.advanceWidth + extras;
    }

    implicitWidth: Math.max(200, Math.min(340, root.measuredWidth))
    implicitHeight: Math.max(40, menuColumn.implicitHeight)
    width: parent ? parent.width : implicitWidth
    height: implicitHeight

    // View-level fade/scale/movement. The parent flips these for the
    // panel-style crossfade; a fresh view is shown without animating.
    property bool animateTransitions: true

    opacity: 1
    scale: 1
    transformOrigin: Item.Center

    Behavior on opacity {
        enabled: root.animateTransitions && Settings.animationsEnabled
        NumberAnimation {
            duration: 180
            easing.type: Easing.OutCubic
        }
    }
    Behavior on scale {
        enabled: root.animateTransitions && Settings.animationsEnabled
        NumberAnimation {
            duration: 180
            easing.type: Easing.OutCubic
        }
    }
    Behavior on y {
        enabled: root.animateTransitions && Settings.animationsEnabled
        NumberAnimation {
            duration: 180
            easing.type: Easing.OutCubic
        }
    }

    TextMetrics {
        id: textMetrics
        text: root.longestText
        font.family: Fonts.regular
        font.pixelSize: root.textSize
    }

    QsMenuOpener {
        id: opener
        menu: root.menuHandle
    }

    Connections {
        target: opener

        function onChildrenChanged() {
            if (root.menuHandle && root.entries.length > 0)
                root.loaded();
        }
    }

    function activate(entry) {
        if (!entry || entry.isSeparator || entry.enabled === false)
            return;
        if (entry.hasChildren) {
            if (typeof entry.updateLayout === "function")
                entry.updateLayout();
            root.subMenuRequested(entry);
            return;
        }
        if (typeof entry.triggered === "function")
            entry.triggered();
        root.actionTriggered();
    }

    Column {
        id: menuColumn
        width: root.width
        spacing: 2

        Item {
            width: menuColumn.width
            height: root.rowHeight
            visible: root.showBack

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

                TintedIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 14
                    height: 14
                    path: Quickshell.shellDir + "/icons/ui/back.svg"
                    tint: Colors.on_surface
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
                onClicked: root.backRequested()
            }
        }

        Rectangle {
            width: Math.max(0, menuColumn.width - root.hPadding * 2)
            x: root.hPadding
            height: 1
            visible: root.showBack
            color: Settings.innerSurface(Colors.surface_container_high)
        }

        Repeater {
            model: root.model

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
