import QtQuick
import qs.services
import qs.components.Networking

// One sparse profile key: a label + an inherit/custom chip above the real
// control (checkbox or slider). A key that is absent from the profile is
// INHERITED: the control shows the live value but editing it starts an
// override. `locked` keys (power-saver shadows/blur/transparency) show
// "forced off" and ignore input.
Column {
    id: root

    required property int barHeight
    // One entry of Profiles.keys: { key, label, kind, from, to, step, unit }.
    property var entry: ({})
    property bool overridden: false
    property bool locked: false
    // Effective value: the profile's override, else the live Settings value.
    property var value: undefined

    signal overrideToggled
    signal valueEdited(var value)

    spacing: 4

    Row {
        id: header

        width: parent.width
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - chip.width - 8
            text: root.entry.label || ""
            color: Colors.on_surface
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.36 * Settings.fontScale)
            elide: Text.ElideRight
        }

        Rectangle {
            id: chip

            anchors.verticalCenter: parent.verticalCenter
            width: chipText.implicitWidth + 20
            height: Math.round(root.barHeight * 0.5)
            radius: Radii.pill(height)
            color: root.locked ? "transparent"
                : (root.overridden ? Colors.primary_container : "transparent")
            border.width: 1
            border.color: root.locked ? Colors.outline_variant
                : (root.overridden ? Colors.primary : Colors.outline)

            Text {
                id: chipText

                anchors.centerIn: parent
                text: root.locked ? "forced off"
                    : (root.overridden ? "custom" : "inherit")
                color: root.locked ? Colors.on_surface_variant
                    : (root.overridden ? Colors.on_primary_container
                        : Colors.on_surface_variant)
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            }

            MouseArea {
                anchors.fill: parent
                enabled: !root.locked
                cursorShape: root.locked ? Qt.ArrowCursor : Qt.PointingHandCursor
                onClicked: root.overrideToggled()
            }
        }
    }

    CheckRow {
        id: boolControl

        width: parent.width
        barHeight: root.barHeight
        label: ""
        visible: (root.entry.kind || "bool") === "bool"
        height: visible ? implicitHeight : 0
        checked: root.locked ? false : !!root.value
        enabled: !root.locked
        onToggled: root.valueEdited(!root.value)
    }

    SliderRow {
        width: parent.width
        barHeight: root.barHeight
        visible: root.entry.kind === "number"
        height: visible ? implicitHeight : 0
        label: ""
        valueText: root.entry.unit === "%"
            ? Math.round((root.value || 0) * 100) + "%"
            : Math.round(root.value || 0) + " px"
        from: root.entry.from !== undefined ? root.entry.from : 0
        to: root.entry.to !== undefined ? root.entry.to : 1
        stepSize: root.entry.step !== undefined ? root.entry.step : 0
        value: root.value === undefined ? 0 : root.value
        enabled: !root.locked
        onMoved: (v) => root.valueEdited(v)
    }
}
