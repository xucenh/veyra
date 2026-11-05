import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.services
import qs.components.Networking
import qs.components.Power

// Power menu: battery status header, power-profile radios, fan max toggle.
// Anchored under the bar's battery indicator.
// Host content inside PopupHost (not a window): activation is driven by the
// host; see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    readonly property int padding: 16
    readonly property int gap: 10

    property real contentWidth: 340
    property real contentHeight: layout.implicitHeight + root.padding * 2

    // ── Battery ──────────────────────────────────────────────────────────
    readonly property var device: UPower.displayDevice
    readonly property bool ready: !!device && device.ready
    readonly property int pct: ready ? Math.round(device.percentage * 100) : 0
    readonly property int state: device ? device.state : UPowerDeviceState.Unknown

    readonly property bool charging: state === UPowerDeviceState.Charging
        || state === UPowerDeviceState.PendingCharge
    readonly property bool full: state === UPowerDeviceState.FullyCharged
    readonly property bool discharging: state === UPowerDeviceState.Discharging
        || state === UPowerDeviceState.PendingDischarge

    readonly property string stateText: {
        if (!ready)
            return "no battery";
        switch (state) {
        case UPowerDeviceState.Charging: return "charging";
        case UPowerDeviceState.PendingCharge: return "charging soon";
        case UPowerDeviceState.Discharging: return "discharging";
        case UPowerDeviceState.PendingDischarge: return "discharging soon";
        case UPowerDeviceState.FullyCharged: return "fully charged";
        case UPowerDeviceState.Empty: return "empty";
        }
        return "unknown";
    }

    // Seconds -> "1h 23m"; blank when the kernel has no estimate (-1/0).
    function formatDuration(sec) {
        if (!sec || sec <= 0)
            return "";
        const total = Math.round(sec / 60);
        const h = Math.floor(total / 60);
        const m = total % 60;
        if (h <= 0)
            return m + "m";
        return h + "h " + m + "m";
    }

    readonly property string timeText: {
        if (!ready)
            return "";
        if (charging && device.timeToFull > 0)
            return root.formatDuration(device.timeToFull) + " to full";
        if (discharging && device.timeToEmpty > 0)
            return root.formatDuration(device.timeToEmpty) + " remaining";
        return "";
    }

    readonly property string energyText: ready
        ? root.fmt(device.energy) + " / " + root.fmt(device.energyCapacity) + " Wh"
        : ""
    readonly property string rateText: {
        if (!ready || device.changeRate <= 0)
            return "";
        const w = device.changeRate.toFixed(1);
        return (charging ? "+" : discharging ? "\u2212" : "") + w + " W";
    }
    readonly property string healthText: ready && device.healthSupported
        ? "health " + Math.round(device.healthPercentage * 100) + "%"
        : ""

    function fmt(v) {
        return (v === undefined || v === null) ? "" : v.toFixed(1);
    }

    onActiveChanged: {
        if (active) {
            Power.startWatch();
            Profiles.ensureLoaded();
        } else {
            Power.stopWatch();
        }
    }

    function focusFirst() {
    }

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

        // ── Header: battery ──────────────────────────────────────────────
        Row {
            width: layout.width
            spacing: 12

            TintedIcon {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(root.barHeight * 0.9 * Settings.iconScale)
                height: width
                path: Power.batteryIcon(root.pct, root.charging, !UPower.onBattery, root.ready)
                tint: root.ready && root.pct < 20 ? Colors.error : Colors.on_surface
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - Math.round(root.barHeight * 0.9) - 12
                spacing: 2

                Row {
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.pct + "%"
                        color: Colors.on_surface
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(root.barHeight * 0.62 * Settings.fontScale)
                        font.bold: true
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.stateText
                        color: root.charging || root.full
      ? Colors.primary : Colors.on_surface_variant
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                    }
                }

                Text {
                    visible: root.timeText !== ""
                    text: root.timeText
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                }
            }
        }

        // Battery level bar.
        Rectangle {
            width: layout.width
            height: 8
            radius: Radii.pill(height)
            color: Settings.innerSurface(Colors.surface_container_highest)

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * (root.pct / 100)
                radius: parent.radius
                color: root.pct <= 15 ? Colors.error : Colors.primary

                Behavior on width {
                    enabled: Settings.animationsEnabled
                    NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                }
                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation { duration: 200 }
                }
            }
        }

        // Secondary battery readouts.
        Text {
            width: layout.width
            text: {
                const parts = [];
                if (root.energyText !== "")
                    parts.push(root.energyText);
                if (root.rateText !== "")
                    parts.push(root.rateText);
                if (root.healthText !== "")
                    parts.push(root.healthText);
                return parts.join("  \u00b7  ");
            }
            visible: text !== ""
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            elide: Text.ElideRight
        }

        // ── Power mode + profile ─────────────────────────────────────────
        // Left column = mode (ACPI platform_profile), right column = the
        // mode's appearance profiles (services/Profiles.qml). Clicking one
        // applies it; switching mode applies that mode's FIRST profile. Both
        // selections are independent.
        Row {
            id: modeHeader
            width: layout.width
            readonly property int colWidth: Math.round((width - root.gap) / 2)
            spacing: root.gap

            Text {
                width: modeHeader.colWidth
                topPadding: 4
                text: "power mode"
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
                font.bold: true
            }

            Text {
                width: modeHeader.colWidth
                topPadding: 4
                text: "profile"
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
                font.bold: true
            }
        }

        Row {
            id: modeBody
            width: layout.width
            readonly property int colWidth: Math.round((width - root.gap) / 2)
            spacing: root.gap

            Column {
                width: modeBody.colWidth
                spacing: 2

                OptionRow {
                    width: parent.width
                    barHeight: root.barHeight
                    glyph: "\udb83\ude63"
                    label: "saver"
                    selected: PowerMode.mode === "power-saver"
                    onActivated: PowerMode.set("power-saver")
                }

                OptionRow {
                    width: parent.width
                    barHeight: root.barHeight
                    glyph: "\uf24e"
                    label: "balanced"
                    selected: PowerMode.mode === "balanced"
                    onActivated: PowerMode.set("balanced")
                }

                OptionRow {
                    width: parent.width
                    barHeight: root.barHeight
                    glyph: "\udb81\udcc5"
                    label: "performance"
                    enabled: PowerProfiles.hasPerformanceProfile
                    selected: PowerMode.mode === "performance"
                    onActivated: {
                        if (PowerProfiles.hasPerformanceProfile)
                            PowerMode.set("performance");
                    }
                }
            }

            Column {
                width: modeBody.colWidth
                spacing: 2

                Repeater {
                    model: Profiles.rowsFor(PowerMode.mode)

                    OptionRow {
                        required property var modelData

                        width: modeBody.colWidth
                        barHeight: root.barHeight
                        label: modelData.name !== "" ? modelData.name : "(unnamed)"
                        selected: Profiles.isActive(modelData.id)
                        onActivated: Profiles.select(modelData.id)
                    }
                }

                Text {
                    width: modeBody.colWidth
                    topPadding: 4
                    visible: Profiles.rowsFor(PowerMode.mode).length === 0
                    text: "no profile"
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                }
            }
        }

        // Degraded-performance note (lap detection / high temperature).
        Text {
            width: layout.width
            visible: PowerProfiles.degradationReason
                !== PerformanceDegradationReason.None
            text: "performance degraded: "
                + PerformanceDegradationReason.toString(
                    PowerProfiles.degradationReason).toLowerCase()
            color: Colors.error
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            wrapMode: Text.WordWrap
        }

        // ── Fan + bar ────────────────────────────────────────────────────
        Text {
            width: layout.width
            topPadding: 4
            text: "fan / bar"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            font.bold: true
        }

        Row {
            width: layout.width
            spacing: 8

            OptionRow {
                id: fanRow
                width: parent.width - floatingToggle.width - 8
                barHeight: root.barHeight
                glyph: "\udb85\udf97"
                label: "maximum speed"
                trailing: Power.fanBusy ? "\u2026"
                    : (Power.fanReady ? Power.fanStatusText : "")
                selected: Power.fanMax
                enabled: !Power.fanBusy
                onActivated: {
                    if (!Power.fanBusy)
                        Power.setFanMax(!Power.fanMax);
                }
            }

            // Floating/sticky bar toggle (md-dock_window / md-dock_top). No
            // lock: a profile that forces the sticky bar can be overridden by
            // hand until the profile is applied again.
            IconButton {
                id: floatingToggle
                barHeight: root.barHeight
                sizeFactor: 1.45
                glyph: Settings.barFloating ? "\u{f10ac}" : "\u{f1513}"
                tint: Settings.barFloating ? Colors.on_primary : Colors.on_surface
                baseColor: Settings.barFloating ? Colors.primary : "transparent"
                hoverColor: Settings.barFloating ? Colors.primary : Settings.innerSurface(Colors.surface_container_high)
                onActivated: Settings.setBarFloating(!Settings.barFloating)
            }
        }
    }
}