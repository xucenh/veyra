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

    property real contentWidth: 360
    property real contentHeight: layout.implicitHeight + root.padding * 2

    // ── Vim cursor ───────────────────────────────────────────────────────
    // Two columns share one cursor layer: "mode" (left) and "profile"
    // (right). j/k move inside the active column, l crosses right (and
    // selects when already on the profile column), h crosses left and acts
    // as Esc from the mode column. Enter/space apply the cursor row.
    property string column: "mode"
    property int modeIndex: -1
    property int profileIndex: -1
    // Mode side: 0 saver, 1 balanced, 2 performance, 3 the fan row below both
    // columns. The fan is reachable only while the mode column is active.
    readonly property int fanIndex: 3
    readonly property var profileRows: Profiles.rowsFor(PowerMode.mode)
    readonly property int modeCount: 4
    readonly property int profileCount: root.profileRows.length
    onProfileRowsChanged: root.profileIndex = Math.min(root.profileIndex,
        root.profileCount - 1)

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

    Keys.onEscapePressed: root.back()
    Keys.onPressed: event => root.handleKey(event)

    function fmt(v) {
        return (v === undefined || v === null) ? "" : v.toFixed(1);
    }

    onActiveChanged: {
        if (active) {
            Power.startWatch();
            Profiles.ensureLoaded();
            root.column = "mode";
            root.modeIndex = -1;
            root.profileIndex = -1;
        } else {
            Power.stopWatch();
        }
    }

    function focusFirst() {
        keys.forceActiveFocus();
    }

    // Esc/h: profile column -> mode column; mode column -> dismiss the popup
    // (the host pops its drill-down stack, so a panel opened from the control
    // center returns there).
    function back() {
        if (root.column !== "mode") {
            root.column = "mode";
            return;
        }
        root.host.dismiss();
    }

    function moveCursor(delta) {
        if (root.column === "mode") {
            root.modeIndex = Math.max(-1, Math.min(root.modeCount - 1,
                root.modeIndex + delta));
            return;
        }
        const n = root.profileCount;
        if (n === 0) {
            root.profileIndex = -1;
            return;
        }
        root.profileIndex = Math.max(-1, Math.min(n - 1,
            root.profileIndex + delta));
    }

    // Enter/space/l-on-profile: apply the cursor row. l on the mode column is
    // a column switch, not an apply.
    function applyCursor() {
        if (root.column === "mode") {
            const i = root.modeIndex;
            if (i < 0)
                return;
            if (i === root.fanIndex) {
                if (!Power.fanBusy)
                    Power.setFanMax(!Power.fanMax);
                return;
            }
            const modes = ["power-saver", "balanced", "performance"];
            if (modes[i] === "performance" && !PowerProfiles.hasPerformanceProfile)
                return;
            PowerMode.set(modes[i]);
            return;
        }
        const row = root.profileRows[root.profileIndex];
        if (row)
            Profiles.select(row.id);
    }

    function handleKey(event) {
        switch (event.text) {
        case "j":
            root.moveCursor(1);
            break;
        case "k":
            root.moveCursor(-1);
            break;
        case "h":
            root.back();
            break;
        case "l":
            if (root.column === "mode")
                root.column = "profile";
            else
                root.applyCursor();
            break;
        case " ":
            root.applyCursor();
            break;
        default:
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                root.applyCursor();
            else
                return;
        }
        event.accepted = true;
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
        // so list keys land here. h/Esc bubble to root.back().
        Item {
            id: keys
            width: parent.width
            height: 0
            focus: root.active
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
                color: root.column === "mode"
                    ? Colors.primary : Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
                font.bold: true
            }

            Text {
                width: modeHeader.colWidth
                topPadding: 4
                text: "profile"
                color: root.column === "profile"
                    ? Colors.primary : Colors.on_surface_variant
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
                    iconSource: PowerMode.modeIcon("power-saver")
                    label: "saver"
                    selected: PowerMode.mode === "power-saver"
                    cursor: root.column === "mode" && root.modeIndex === 0
                    onActivated: PowerMode.set("power-saver")
                }

                OptionRow {
                    width: parent.width
                    barHeight: root.barHeight
                    iconSource: PowerMode.modeIcon("balanced")
                    label: "balanced"
                    selected: PowerMode.mode === "balanced"
                    cursor: root.column === "mode" && root.modeIndex === 1
                    onActivated: PowerMode.set("balanced")
                }

                OptionRow {
                    width: parent.width
                    barHeight: root.barHeight
                    iconSource: PowerMode.modeIcon("performance")
                    label: "performance"
                    enabled: PowerProfiles.hasPerformanceProfile
                    selected: PowerMode.mode === "performance"
                    cursor: root.column === "mode" && root.modeIndex === 2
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
                        required property int index

                        width: modeBody.colWidth
                        barHeight: root.barHeight
                        label: modelData.name !== "" ? modelData.name : "(unnamed)"
                        selected: Profiles.isActive(modelData.id)
                        cursor: root.column === "profile" && index === root.profileIndex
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

        // ── Fan ──────────────────────────────────────────────────────────
        Text {
            width: layout.width
            topPadding: 4
            text: "fan"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
            font.bold: true
        }

        OptionRow {
            id: fanRow
            width: layout.width
            barHeight: root.barHeight
            glyph: "\udb85\udf97"
            label: "maximum speed"
            trailing: Power.fanBusy ? "\u2026"
                : (Power.fanReady ? Power.fanStatusText : "")
            selected: Power.fanMax
            cursor: root.column === "mode" && root.modeIndex === root.fanIndex
            enabled: !Power.fanBusy
            onActivated: {
                if (!Power.fanBusy)
                    Power.setFanMax(!Power.fanMax);
            }
        }
    }
}