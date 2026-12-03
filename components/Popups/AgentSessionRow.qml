import QtQuick
import qs.services

// One session row, shared by both lists in the Agents panel's Sessions tab.
// Hermes and omp rows differ only in what fills `chip`/`detail`/`meta`; the
// layout (title, source chip, secondary text, age, count/cost, delete button)
// is identical, so it lives here instead of twice inside the panel.
// The row draws no background: PillList's moving pill is the selection and its
// own hover layer is the mouse feedback (the panel wires `hoverChanged` to the
// list's hoverIndex).
Item {
    id: root

    required property int barHeight
    property string title: ""
    property string chip: ""
    property string detail: ""
    property string age: ""
    property string meta: ""
    property bool selected: false
    // The "new session" option uses this row too, but must not expose a
    // delete ×: it is an action row, not a stored session.
    property bool deletable: true

    signal activated
    signal deleteRequested
    signal hoverChanged(bool over)

    readonly property color primaryText: root.selected ? Colors.on_primary : Colors.on_surface
    readonly property color secondaryText: root.selected ? Colors.on_primary : Colors.on_surface_variant

    // Row click = open the session (the panel closes first so the terminal can
    // take the keyboard). Declared before the delete button so the button is
    // on top of the overlap and wins its click.
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: root.hoverChanged(true)
        onExited: root.hoverChanged(false)
        onClicked: root.activated()
    }

    Rectangle {
        id: chipBadge
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        visible: root.chip !== ""
        width: chipLabel.implicitWidth + 12
        height: Math.round(root.barHeight * 0.5)
        radius: Radii.pill(height)
        color: "transparent"
        border.width: 1
        border.color: root.selected ? Colors.on_primary : Colors.outline_variant

        Text {
            id: chipLabel
            anchors.centerIn: parent
            text: root.chip
            color: root.secondaryText
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.26 * Settings.fontScale)
        }
    }

    Text {
        id: ageText
        anchors.right: deleteButton.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        text: root.age
        color: root.secondaryText
        font.family: Fonts.fixed
        font.pixelSize: Math.round(root.barHeight * 0.28 * Settings.fontScale)
    }

    Text {
        id: metaText
        anchors.right: ageText.left
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: root.meta
        color: root.secondaryText
        font.family: Fonts.fixed
        font.pixelSize: Math.round(root.barHeight * 0.28 * Settings.fontScale)
        visible: text !== ""
    }

    Text {
        id: detailText
        anchors.right: metaText.visible ? metaText.left : ageText.left
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, 220)
        text: root.detail
        color: root.secondaryText
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
        horizontalAlignment: Text.AlignRight
        elide: Text.ElideRight
        visible: root.detail !== ""
    }

    Text {
        id: titleText
        anchors.left: root.chip !== "" ? chipBadge.right : parent.left
        anchors.leftMargin: root.chip !== "" ? 10 : 14
        anchors.right: detailText.visible
            ? detailText.left
            : metaText.visible ? metaText.left : ageText.left
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        text: root.title
        color: root.primaryText
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
        elide: Text.ElideRight
    }

    // Delete affordance. It is declared after the row MouseArea so this small
    // target takes the click; the confirmation itself lives in the panel.
    Rectangle {
        id: deleteButton
        anchors.right: parent.right
        anchors.rightMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        visible: root.deletable
        width: Math.round(root.barHeight * 0.6)
        height: width
        radius: Radii.pill(width)
        color: deleteHover.containsMouse
            ? Settings.innerSurface(Colors.error_container)
            : "transparent"

        Text {
            anchors.centerIn: parent
            text: "×"
            color: deleteHover.containsMouse
                ? Colors.on_error_container
                : root.secondaryText
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.44 * Settings.fontScale)
        }

        MouseArea {
            id: deleteHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.deleteRequested()
        }
    }
}
