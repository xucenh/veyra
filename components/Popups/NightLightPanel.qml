import QtQuick
import qs.services
import qs.components.Networking

// Blue-light filter panel: on/off toggle + a single warmth (Kelvin) control.
// The filter itself is applied natively by the qsnative nightlight daemon; this
// only edits NightLight state. No brightness/gamma controls by design.
// Host content inside PopupHost (not a window): stateless, no activation
// hooks; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    function focusFirst() {
    }

    readonly property int padding: 16
    readonly property int gap: 12

    // Presets chosen to span the useful evening range: strong warm -> neutral.
    readonly property var presets: [
        { label: "candle", temp: 2700 },
        { label: "cozy", temp: 3400 },
        { label: "warm", temp: 4000 },
        { label: "soft", temp: 5000 },
        { label: "day", temp: 6500 }
    ]

    property real contentWidth: 320
    property real contentHeight: layout.implicitHeight + root.padding * 2

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap
        height: Math.max(implicitHeight, 0)

        // Focus holder (no input field here): gives the window a focus target
        // so Esc reaches us and closes the host.
        Item {
            width: parent.width
            height: 0
            focus: root.active
            Keys.onEscapePressed: root.host.close()
        }

        // ── Header ───────────────────────────────────────────────────────
        Row {
            width: layout.width
            spacing: 10

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\u{f0594}"
                color: NightLight.enabled ? Colors.primary : Colors.on_surface
                font.family: Fonts.icons
                font.pixelSize: Math.round(root.barHeight * 0.5 * Settings.fontScale)

                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation { duration: 150 }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x - toggle.width - 12
                text: "night light"
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.46 * Settings.fontScale)
                font.bold: true
                elide: Text.ElideRight
            }

            ToggleSwitch {
                id: toggle
                anchors.verticalCenter: parent.verticalCenter
                barHeight: root.barHeight
                checked: NightLight.enabled
                onToggled: NightLight.setEnabled(checked)
            }
        }

        // ── Warmth ───────────────────────────────────────────────────────
        SliderRow {
            width: layout.width
            barHeight: root.barHeight
            glyph: "\u{f00e0}"
            label: "warmth"
            valueText: NightLight.temperature + "K \u00b7 " + NightLight.tempLabel
            from: NightLight.minTemp
            to: NightLight.maxTemp
            stepSize: 100
            value: NightLight.temperature
            onMoved: v => NightLight.setTemperature(v)
        }

        // ── Presets ──────────────────────────────────────────────────────
        Row {
            id: presetRow
            width: layout.width
            spacing: 6

            readonly property real chipWidth: (width - spacing * (root.presets.length - 1))
                / root.presets.length

            Repeater {
                model: root.presets

                delegate: Rectangle {
                    required property var modelData

                    width: presetRow.chipWidth
                    height: Math.round(root.barHeight * 1.02)
                    radius: Radii.pill(height)
                    color: selected
                        ? Colors.primary
                        : (chipHover.containsMouse ? Settings.innerSurface(Colors.surface_container_highest)
                                                   : Settings.innerSurface(Colors.surface_container_high))

                    readonly property bool selected:
                        NightLight.temperature === modelData.temp

                    Behavior on color {
                        enabled: Settings.animationsEnabled
                        ColorAnimation { duration: 150 }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: modelData.label
                        color: parent.selected ? Colors.on_primary : Colors.on_surface
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                        font.bold: parent.selected
                    }

                    MouseArea {
                        id: chipHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            NightLight.setTemperature(modelData.temp);
                            if (!NightLight.enabled)
                                NightLight.setEnabled(true);
                        }
                    }
                }
            }
        }

        Text {
            width: layout.width
            text: NightLight.enabled
                ? "filter active \u2014 screen whites are warmed"
                : "off \u2014 tap a preset or the switch to enable"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.28 * Settings.fontScale)
            elide: Text.ElideRight
        }
    }
}
