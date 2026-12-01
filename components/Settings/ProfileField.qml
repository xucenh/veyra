import QtQuick
import qs.services
import qs.components.Networking

// One sparse profile key: a label + an inherit/custom chip above the real
// control (checkbox or slider). A key that is absent from the profile is
// INHERITED: the control shows the live value but editing it starts an
// override; clearing the chip inherits again.
Column {
    id: root

    required property int barHeight
    // One entry of Profiles.keys: { key, label, kind, from, to, step, unit }.
    property var entry: ({})
    property bool overridden: false
    // Effective value: the profile's override, else the live Settings value.
    property var value: undefined

    signal overrideToggled
    signal valueEdited(var value)

    spacing: 4

    // Slider value text for the new tuning keys. "%" is a ratio shown as a
    // percentage, "px" a pixel count, "x" a multiplier; `decimals` controls
    // fixed precision (0 = integer).
    function formatValue() {
        const v = Number(root.value === undefined ? 0 : root.value);
        if (root.entry.unit === "%")
            return Math.round(v * 100) + "%";
        const d = root.entry.decimals | 0;
        const text = d > 0 ? v.toFixed(d) : String(Math.round(v));
        if (root.entry.unit === "px")
            return text + " px";
        if (root.entry.unit === "x")
            return text + "×";
        return text;
    }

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
            color: root.overridden ? Colors.primary_container : "transparent"
            border.width: 1
            border.color: root.overridden ? Colors.primary : Colors.outline

            Text {
                id: chipText

                anchors.centerIn: parent
                text: root.overridden ? "custom" : "inherit"
                color: root.overridden ? Colors.on_primary_container
                    : Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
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
        checked: !!root.value
        onToggled: root.valueEdited(!root.value)
    }

    SliderRow {
        width: parent.width
        barHeight: root.barHeight
        visible: root.entry.kind === "number"
        height: visible ? implicitHeight : 0
        label: ""
        valueText: root.formatValue()
        from: root.entry.from !== undefined ? root.entry.from : 0
        to: root.entry.to !== undefined ? root.entry.to : 1
        stepSize: root.entry.step !== undefined ? root.entry.step : 0
        value: root.value === undefined ? 0 : root.value
        onMoved: (v) => root.valueEdited(v)
    }

    FieldLabel {
        width: parent.width
        barHeight: root.barHeight
        visible: root.entry.kind === "text"
        height: visible ? implicitHeight : 0
        label: ""
        placeholder: root.entry.placeholder || ""
        value: root.value === undefined ? "" : String(root.value)
        onEdited: (v) => root.valueEdited(v)
    }
}
