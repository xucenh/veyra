import QtQuick
import qs.services

// Compositor-agnostic workspace strip: one sliding indicator + one pill per
// entry. The backend (WorkspacesHyprland / WorkspacesNiri) supplies PLAIN DATA
// only — this file must never import Quickshell.Hyprland or Niri, so exactly
// one compositor module is loaded per session.
//
// `entries`: array of plain objects, in render order (the backend applies its
// own visibility rules and only lists slots that must render):
//   key      opaque slot identity (Hyprland: absolute workspace id, -98 =
//            magic; niri: workspace id). Passed back through `activated`.
//   label    pill text
//   active   visible workspace of this bar's monitor (exactly one) -> the pill
//   focused  that workspace also holds keyboard focus -> `primary` pill,
//            otherwise the pill is `secondary` (a monitor that is not focused
//            still shows which of its workspaces is the visible one)
//   urgent   attention flag -> error tint while inactive
//   wide     uses `wideWidth` as its base width (Hyprland magic slot)
//   fitLabel grow past the base width to fit the label (magic, niri names)
//   intro    slide in from the left when it first appears (magic)
//
// Built as a faithful extraction of the old inline Workspaces.qml visuals:
// same sizes, gaps, durations, curves and conditions — only the data source
// moved out.
Item {
    id: root

    required property int barHeight
    property var entries: []
    signal activated(key: var)

    readonly property int normalSize: Math.round(barHeight * 0.56)
    readonly property int activeWidth: Math.round(barHeight * 0.98)
    readonly property int wideWidth: Math.round(barHeight * 1.3)
    readonly property int gap: Math.max(3, Math.round(normalSize * 0.5))

    implicitWidth: contentWidth
    implicitHeight: barHeight

    // Animate the container width so siblings laid out after us in the bar
    // (e.g. the media tray) glide instead of snapping when slots are
    // added/removed or the active pill widens. Same duration/curve as the
    // pill slides so the whole train moves together.
    Behavior on implicitWidth {
        enabled: Settings.animationsEnabled
        NumberAnimation {
            duration: 240
            easing.type: Easing.OutCubic
        }
    }

    // Measured label widths (key -> px), written by the pill Text items and
    // read only by `fitLabel` entries, so a long label (niri workspace name,
    // Hyprland "magic") can never clip. Replaced as a new object so bindings
    // re-evaluate. Fixed-width pills ignore this map entirely.
    property var labelWidths: ({})

    function setLabelWidth(key: var, w: real) {
        const k = String(key);
        if (root.labelWidths[k] === w)
            return;
        const next = Object.assign({}, root.labelWidths);
        next[k] = w;
        root.labelWidths = next;
    }

    function entryOf(key: var): var {
        for (const s of root.entries) {
            if (s.key === key)
                return s;
        }
        return null;
    }

    // Base width from state, then optional label fit. Mirrors the old
    // slotWidthOf: magic = max(magicWidth, text + 16), fixed = active/normal.
    function slotWidthOf(e: var): real {
        if (!e)
            return 0;
        const base = e.wide ? root.wideWidth : (e.active ? root.activeWidth : root.normalSize);
        if (!e.fitLabel)
            return base;
        return Math.max(base, Math.ceil(root.labelWidths[String(e.key)] || 0) + 16);
    }

    function slotXAt(i: int): real {
        let x = 0;
        for (let k = 0; k < i; k++)
            x += root.slotWidthOf(root.entries[k]) + root.gap;
        return x;
    }

    readonly property int activeIndex: {
        for (let i = 0; i < root.entries.length; i++) {
            if (root.entries[i].active)
                return i;
        }
        return -1;
    }

    // Pill COLOUR follows the focus state of the visible workspace: `primary`
    // while this monitor/workspace holds keyboard focus, `secondary` otherwise.
    // One pill per monitor, never two.
    readonly property bool activeFocused: root.activeIndex >= 0 && !!root.entries[root.activeIndex].focused

    readonly property real contentWidth: {
        let w = 0;
        for (let i = 0; i < root.entries.length; i++)
            w += root.slotWidthOf(root.entries[i]) + root.gap;
        return root.entries.length > 0 ? w - root.gap : 0;
    }

    Rectangle {
        id: indicator

        visible: root.activeIndex >= 0
        y: (root.height - height) / 2
        height: root.normalSize
        width: root.activeIndex >= 0 ? root.slotWidthOf(root.entries[root.activeIndex]) : 0
        x: root.activeIndex >= 0 ? root.slotXAt(root.activeIndex) : 0
        radius: Radii.pill(height)
        color: root.activeFocused ? Colors.primary : Colors.secondary

        Behavior on color {
            enabled: Settings.animationsEnabled
            ColorAnimation {
                duration: 220
                easing.type: Easing.InOutQuad
            }
        }
        Behavior on x {
            enabled: Settings.animationsEnabled
            NumberAnimation {
                duration: 240
                easing.type: Easing.OutCubic
            }
        }
        Behavior on width {
            enabled: Settings.animationsEnabled
            NumberAnimation {
                duration: 220
                easing.type: Easing.OutCubic
            }
        }
    }

    Repeater {
        model: root.entries.length

        Rectangle {
            id: pill

            required property int index

            // Guarded reads: the delegate can briefly outlive the entry that
            // was at this index while the backend rebuilds `entries`.
            readonly property var entry: root.entries[index] || null
            readonly property var entryKey: pill.entry ? pill.entry.key : null
            readonly property bool active: pill.entry ? !!pill.entry.active : false
            readonly property bool focused: pill.entry ? !!pill.entry.focused : false
            readonly property bool fitLabel: pill.entry ? !!pill.entry.fitLabel : false
            readonly property bool intro: pill.entry ? !!pill.entry.intro : false

            property bool animating: true
            property real introOffset: 0

            visible: pill.entry !== null
            width: root.slotWidthOf(pill.entry)
            height: root.normalSize
            y: (root.height - height) / 2
            x: root.slotXAt(pill.index)
            radius: Radii.pill(height)
            // Material state layer: inactive pills get a surface tint on hover.
            // The pill is already a full pill/circle (radius = height/2).
            color: (!pill.active && pillArea.containsMouse) ? Settings.innerSurface(Colors.surface_container_highest) : "transparent"

            Behavior on color {
                enabled: Settings.animationsEnabled
                ColorAnimation {
                    duration: 150
                    easing.type: Easing.InOutQuad
                }
            }

            transform: Translate {
                x: pill.introOffset

                Behavior on x {
                    enabled: (pill.animating) && Settings.animationsEnabled
                    NumberAnimation {
                        duration: 240
                        easing.type: Easing.OutCubic
                    }
                }
            }

            function resetIntro(instant: bool) {
                pill.animating = false;
                pill.introOffset = -(root.slotWidthOf(pill.entry) + root.gap);
                if (!instant) {
                    Qt.callLater(() => {
                        pill.animating = true;
                        pill.introOffset = 0;
                    });
                }
            }

            onVisibleChanged: {
                if (!pill.intro)
                    return;
                if (visible)
                    pill.resetIntro(false);
                else
                    pill.resetIntro(true);
            }

            Component.onCompleted: {
                if (pill.intro)
                    pill.resetIntro(!visible);
            }

            Behavior on x {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on width {
                enabled: Settings.animationsEnabled
                NumberAnimation {
                    duration: 220
                    easing.type: Easing.OutCubic
                }
            }

            Text {
                anchors.centerIn: parent
                text: pill.entry ? String(pill.entry.label) : ""
                color: pill.active ? (pill.focused ? Colors.on_primary : Colors.on_secondary) : (pill.entry && pill.entry.urgent ? Colors.error : Colors.on_surface_variant)
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.normalSize * 0.72 * Settings.fontScale)
                font.bold: pill.active

                onImplicitWidthChanged: {
                    if (pill.fitLabel)
                        root.setLabelWidth(pill.entryKey, implicitWidth);
                }
                Component.onCompleted: {
                    if (pill.fitLabel)
                        root.setLabelWidth(pill.entryKey, implicitWidth);
                }

                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation {
                        duration: 220
                        easing.type: Easing.InOutQuad
                    }
                }
            }

            MouseArea {
                id: pillArea

                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.activated(pill.entryKey)
            }
        }
    }
}
