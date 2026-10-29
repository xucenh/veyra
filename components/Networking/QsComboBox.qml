import QtQuick
import QtQuick.Templates as T
import QtQuick.Controls.Basic as B
import Quickshell.Widgets
import qs.services

// Shared dropdown: the Qt "Basic" style's ComboBox, imported qualified (B.*) so
// the platform QQC2 style can never touch it. The active style on this box is
// org.kde.desktop (qt6ct -> Breeze): its ComboBox.qml expects ITS OWN TextField
// contentItem and calls positionToRectangle on it, and builds a Menu popup --
// against our overrides it threw TypeErrors on every evaluation. Basic is the
// style built for customization and calls no methods on contentItem/indicator/
// background. Keep every Controls type here B.-qualified (enums via T., see
// QtQuick.Templates: T.Popup.CloseOnEscape etc.).
// - The delegate MUST stay an AbstractButton derivative (B.ItemDelegate):
//   ComboBox C++ only wires click-activation and hover-highlight through
//   AbstractButton::clicked/hoveredChanged (qquickcombobox.cpp createdItem).
// - Outside-press + Esc close (CloseOnPressOutside).
// - Slim 6px scrollbar past maxRows.
// - Wheel trapped: modal overlay eats wheel/mouse behind the popup, so the
//   view underneath never scrolls when the list is at its start/end.
// - targetIndex is the caller's source of truth; stray currentIndex changes
//   (arrow-cycling a closed box, dismiss without picking) are reverted.
//
// Layout rule (design rule 6): the button text sits at the same 12px left
// margin as text fields. The face (icon + label) is drawn by sibling items
// anchored to the box — NOT by ComboBox.contentItem — so nothing the control
// does to a custom content item (positioning/sizing) can move the text. Same
// for the popup rows: the delegate's children anchor to the delegate itself.
Item {
    id: root

    required property int barHeight
    property string label: ""
    property var options: []
    property string textRole: "label"
    property string iconRole: ""
    property bool mono: false
    property bool dropUp: false
    property int maxRows: 6
    property string fallbackText: ""
    property int targetIndex: -1
    property bool _sync: false

    signal activated(int index)
    signal opened
    signal closed

    readonly property bool open: combo.popup.visible
    readonly property int labelHeight: Math.round(barHeight * 0.5)
    readonly property int boxHeight: Math.round(barHeight * 0.86)
    readonly property int rowH: Math.round(barHeight * 0.78)
    readonly property string displayLabel: root.textOf(combo.currentIndex)
    readonly property string displayIcon: root.iconOf(combo.currentIndex)

    function close() {
        combo.popup.close();
    }

    function textOf(i: int): string {
        if (i < 0 || i >= root.options.length)
            return root.fallbackText;
        const o = root.options[i];
        if (typeof o === "string")
            return o;
        if (root.textRole !== "" && o[root.textRole] !== undefined)
            return String(o[root.textRole]);
        return String(o.label ?? o.name ?? root.fallbackText);
    }

    function iconOf(i: int): string {
        if (root.iconRole === "" || i < 0 || i >= root.options.length)
            return "";
        const o = root.options[i];
        if (typeof o === "string")
            return "";
        return o[root.iconRole] || "";
    }

    function _push() {
        _sync = true;
        combo.currentIndex = root.targetIndex;
        _sync = false;
    }

    onTargetIndexChanged: root._push()
    onOptionsChanged: root._push()

    implicitHeight: (root.label !== "" ? labelHeight + 6 : 0) + boxHeight
    implicitWidth: 220

    z: root.open ? 100 : 0

    Component.onCompleted: root._push()

    Text {
        id: labelText
        anchors.left: parent.left
        anchors.top: parent.top
        visible: root.label !== ""
        text: root.label
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
    }

    B.ComboBox {
        id: combo
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: root.label !== "" ? root.labelHeight + 6 : 0
        height: root.boxHeight
        enabled: root.enabled
        hoverEnabled: true
        model: root.options
        padding: 0
        font.family: root.mono ? Fonts.fixed : Fonts.regular

        onActivated: (i) => root.activated(i)
        onCurrentIndexChanged: {
            if (!root._sync && !popup.visible)
                root._push();
        }

        // Empty: the face below draws the icon + label at a fixed margin.
        contentItem: Item {}

        background: Rectangle {
            radius: Radii.pill(root.boxHeight)
            color: combo.enabled && combo.hovered ? Colors.surface_container_highest : Colors.surface_container_high
            border.width: 1
            border.color: root.open ? Colors.primary : Colors.outline_variant
        }

        indicator: Text {
            x: combo.width - width - 12
            y: (combo.height - height) / 2
            text: "\u{f0140}"
            rotation: root.open ? 180 : 0
            color: Colors.on_surface_variant
            font.family: Fonts.icons
            font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)

            Behavior on rotation {
                enabled: Settings.animationsEnabled
                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
            }
        }

        delegate: B.ItemDelegate {
            id: del
            required property int index

            width: root.width - 8
            height: root.rowH
            hoverEnabled: true
            highlighted: combo.highlightedIndex === index
            padding: 0

            readonly property bool current: combo.currentIndex === del.index

            background: Rectangle {
                radius: Radii.pill(del.height)
                color: (del.hovered || del.highlighted || del.down)
                    ? Colors.surface_container_high : "transparent"
            }

            // Direct children with explicit anchors: geometry comes from the
            // delegate's own rect, never from contentItem sizing.
            IconImage {
                id: delIcon
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                implicitSize: Math.round(root.barHeight * 0.44)
                source: root.iconOf(del.index)
                visible: source !== ""
            }

            Text {
                anchors.left: delIcon.visible ? delIcon.right : parent.left
                anchors.leftMargin: delIcon.visible ? 8 : 12
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: root.textOf(del.index)
                color: del.current ? Colors.primary : Colors.on_surface
                font.family: root.mono ? Fonts.fixed : Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }

        popup: B.Popup {
            y: root.dropUp ? -implicitHeight - 4 : combo.height + 4
            width: combo.width
            implicitHeight: Math.min(root.options.length, root.maxRows) * root.rowH + 8
            padding: 4
            modal: true
            dim: false
            closePolicy: T.Popup.CloseOnEscape | T.Popup.CloseOnPressOutside

            background: Rectangle {
                radius: Radii.fixed(10)
                color: Colors.surface_container_highest
                border.width: 1
                border.color: Colors.outline_variant
            }

            contentItem: ListView {
                id: listView
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: combo.popup.visible ? combo.delegateModel : null

                T.ScrollBar.vertical: B.ScrollBar {
                    policy: T.ScrollBar.AsNeeded
                    implicitWidth: 6
                    padding: 0

                    background: Item {
                        implicitWidth: 6
                    }
                    contentItem: Rectangle {
                        implicitWidth: 6
                        radius: Radii.fixed(3)
                        color: Colors.primary
                    }
                }
            }

            onVisibleChanged: {
                if (visible) {
                    root.opened();
                    if (combo.currentIndex >= 0)
                        Qt.callLater(() => listView.positionViewAtIndex(combo.currentIndex, ListView.Contain));
                } else {
                    root._push();
                    root.closed();
                }
            }
        }
    }

    // Button face: icon + label anchored to the box's own rect, text at the
    // 12px field margin. Neither item handles mouse, so clicks fall through
    // to the ComboBox underneath.
    IconImage {
        id: faceIcon
        anchors.left: combo.left
        anchors.leftMargin: 12
        anchors.verticalCenter: combo.verticalCenter
        implicitSize: Math.round(root.barHeight * 0.44)
        source: root.displayIcon
        opacity: combo.enabled ? 1 : 0.5
        visible: source !== ""
    }

    Text {
        anchors.left: faceIcon.visible ? faceIcon.right : combo.left
        anchors.leftMargin: faceIcon.visible ? 8 : 12
        anchors.right: combo.right
        anchors.rightMargin: 34
        anchors.verticalCenter: combo.verticalCenter
        text: root.displayLabel
        color: combo.enabled ? Colors.on_surface : Colors.on_surface_variant
        font.family: root.mono ? Fonts.fixed : Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
        elide: Text.ElideRight
        maximumLineCount: 1
    }
}
