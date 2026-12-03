import QtQuick
import qs.services

// One agent (hermes / omp) in the Agents panel's first view. The panel is a
// two-step drill-down: this row picks WHICH store to browse, then the panel
// shows that agent's session list. Kept separate from AgentSessionRow because
// an agent has no age/message/cost/delete fields — only a name, a count and a
// chevron promising the next view.
Item {
    id: root

    required property int barHeight
    property string title: ""
    property string detail: ""
    property bool selected: false

    signal activated
    signal hoverChanged(bool over)

    readonly property color primaryText: root.selected ? Colors.on_primary : Colors.on_surface
    readonly property color secondaryText: root.selected ? Colors.on_primary : Colors.on_surface_variant

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: root.hoverChanged(true)
        onExited: root.hoverChanged(false)
        onClicked: root.activated()
    }

    Text {
        id: titleText
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        text: root.title
        color: root.primaryText
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
        font.bold: true
    }

    Text {
        anchors.right: chevron.left
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        text: root.detail
        color: root.secondaryText
        font.family: Fonts.fixed
        font.pixelSize: Math.round(root.barHeight * 0.28 * Settings.fontScale)
    }

    Text {
        id: chevron
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        text: "›"
        color: root.secondaryText
        font.family: Fonts.regular
        font.pixelSize: Math.round(root.barHeight * 0.5 * Settings.fontScale)
    }
}
