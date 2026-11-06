import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs.services

// One row of the custom tray menu. The row is presentation only: the menu
// content decides whether a click opens a submenu, triggers the entry, or
// closes the menu. Keeping that logic out of the delegate also keeps a
// destroyed menu tree from evaluating stale callbacks mid-fade.
Item {
    id: root

    required property var entry

    property int rowHeight: 34
    property int textSize: Math.round(13 * Settings.fontScale)
    property int iconSize: 16
    property int separatorHeight: 9
    property int hPadding: 12
    property int gap: 8

    signal activated

    readonly property bool isSeparator: root.entry ? root.entry.isSeparator === true : false
    readonly property bool rowEnabled: root.entry ? root.entry.enabled !== false : false
    readonly property bool checked: root.entry ? root.entry.checkState === Qt.Checked : false
    readonly property bool partiallyChecked: root.entry ? root.entry.checkState === Qt.PartiallyChecked : false
    readonly property bool isCheckBox: root.entry ? root.entry.buttonType === QsMenuButtonType.CheckBox : false
    readonly property bool isRadio: root.entry ? root.entry.buttonType === QsMenuButtonType.RadioButton : false
    readonly property bool hasCheck: root.isCheckBox || root.isRadio
    readonly property bool hasIcon: root.entry ? (root.entry.icon || "") !== "" : false
    readonly property bool hasChildren: root.entry ? root.entry.hasChildren === true : false
    readonly property string label: {
        const text = root.entry && root.entry.text ? String(root.entry.text) : "";
        return text.replace(/[\n\r\t]+/g, " ");
    }

    implicitWidth: 200
    implicitHeight: root.isSeparator ? root.separatorHeight : root.rowHeight

    Rectangle {
        anchors.centerIn: parent
        width: Math.max(0, parent.width - root.hPadding * 2)
        height: 1
        visible: root.isSeparator
        color: Settings.innerSurface(Colors.surface_container_high)
    }

    Rectangle {
        id: rowBackground
        anchors.fill: parent
        visible: !root.isSeparator
        radius: Radii.pill(height)
        color: !root.rowEnabled ? "transparent"
            : rowMouse.pressed ? Settings.innerSurface(Colors.surface_container_highest)
            : rowMouse.containsMouse ? Settings.innerSurface(Colors.surface_container_high)
            : "transparent"
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: root.hPadding
        anchors.rightMargin: root.hPadding
        anchors.topMargin: 0
        anchors.bottomMargin: 0
        spacing: root.gap
        visible: !root.isSeparator

        // Checkbox / radio column. A radio uses a filled circle; a checkbox
        // uses a check glyph so both stay readable at the compact row height.
        Item {
            Layout.preferredWidth: root.iconSize
            Layout.preferredHeight: root.iconSize
            Layout.alignment: Qt.AlignVCenter
            visible: root.hasCheck

            Rectangle {
                anchors.centerIn: parent
                width: 14
                height: 14
                radius: root.isRadio ? Radii.pill(width) : Radii.fixed(4)
                color: (root.checked || root.partiallyChecked) ? Colors.primary : "transparent"
                border.width: 1
                border.color: (root.checked || root.partiallyChecked) ? Colors.primary : Colors.outline

                Text {
                    anchors.centerIn: parent
                    visible: root.isCheckBox && root.checked
                    text: "\u{f012c}"
                    color: Colors.on_primary
                    font.family: Fonts.icons
                    font.pixelSize: 10
                }
            }
        }

        IconImage {
            Layout.preferredWidth: root.iconSize
            Layout.preferredHeight: root.iconSize
            Layout.alignment: Qt.AlignVCenter
            implicitSize: root.iconSize
            source: root.hasIcon ? root.entry.icon : ""
            visible: root.hasIcon
            smooth: true
            mipmap: true
        }

        Text {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignVCenter
            text: root.label
            color: root.rowEnabled ? Colors.on_surface : Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: root.textSize
            elide: Text.ElideRight
            wrapMode: Text.NoWrap
            maximumLineCount: 1
            verticalAlignment: Text.AlignVCenter
        }

        Text {
            Layout.preferredWidth: root.iconSize
            Layout.preferredHeight: root.iconSize
            Layout.alignment: Qt.AlignVCenter
            visible: root.hasChildren
            text: "\u{f0142}"
            color: Colors.on_surface_variant
            font.family: Fonts.icons
            font.pixelSize: 14
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }

    MouseArea {
        id: rowMouse
        anchors.fill: parent
        enabled: !root.isSeparator && root.rowEnabled
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: root.rowEnabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.activated()
    }
}
