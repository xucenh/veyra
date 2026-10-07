import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services

Item {
    id: root

    required property int barHeight
    property var monitor: null

    readonly property int normalSize: Math.round(barHeight * 0.56)
    readonly property int activeWidth: Math.round(barHeight * 0.98)
    readonly property int magicWidth: Math.round(barHeight * 1.3)
    readonly property int gap: Math.max(3, Math.round(normalSize * 0.5))

    readonly property int magicId: -98
    readonly property int maxWorkspaces: 10
    readonly property var allIds: {
        const ids = [magicId];
        for (let i = 1; i <= maxWorkspaces; i++)
            ids.push(i);
        return ids;
    }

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

    property int stateRevision: 0

    // Measured width of the "magic" label, written by the magic pill's Text
    // item. The magic slot sizes to its label (never smaller than magicWidth)
    // so the text always fits; pill and indicator both go through
    // slotWidthOf, and their width Behaviors animate every change.
    property real magicTextWidth: 0

    function roman(n: int): string {
        const table = ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"];
        return n >= 1 && n <= 10 ? table[n] : String(n);
    }

    function workspaceById(id: int): var {
        stateRevision;
        return Hyprland.workspaces.values.find(w => w.id === id);
    }

    function belongs(ws): bool {
        if (!monitor)
            return true;
        return !!ws.monitor && ws.monitor.name === monitor.name;
    }

    function live(ws): bool {
        return ws.focused || ws.active || ws.toplevels.values.length > 0;
    }

    function slotVisible(id: int): bool {
        stateRevision;
        const ws = workspaceById(id);
        if (!ws)
            return false;
        if (id === magicId)
            return belongs(ws);
        return belongs(ws) && live(ws);
    }

    function isActive(id: int): bool {
        stateRevision;
        const ws = workspaceById(id);
        if (!ws)
            return false;
        if (id === magicId) {
            // Quickshell never flags the special workspace `active`, so
            // detect it through the globally focused workspace instead.
            const fw = Hyprland.focusedWorkspace;
            return !!fw && fw.id === magicId && belongs(ws);
        }
        if (monitor)
            return ws.active;
        return ws.focused || ws.active;
    }

    function slotWidthOf(id: int): int {
        if (id === magicId)
            return Math.max(magicWidth, Math.ceil(magicTextWidth) + 16);
        return isActive(id) ? activeWidth : normalSize;
    }

    function slotX(id: int): real {
        stateRevision;
        let x = 0;
        for (const other of allIds) {
            if (other === id)
                break;
            if (slotVisible(other))
                x += slotWidthOf(other) + gap;
        }
        return x;
    }

    readonly property int activeId: {
        stateRevision;
        for (const id of allIds)
            if (slotVisible(id) && isActive(id))
                return id;
        return -1;
    }

    readonly property real contentWidth: {
        stateRevision;
        let w = 0;
        let any = false;
        for (const id of allIds) {
            if (!slotVisible(id))
                continue;
            w += slotWidthOf(id) + gap;
            any = true;
        }
        return any ? w - gap : 0;
    }

    function activate(id: int) {
        if (id === magicId) {
            if (monitor)
                Hyprland.dispatch("hl.dsp.focus({ monitor = \"" + monitor.name + "\" })");
            Hyprland.dispatch("hl.dsp.workspace.toggle_special(\"magic\")");
            return;
        }
        const ws = workspaceById(id);
        if (ws)
            ws.activate();
        else
            Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + id + "\" })");
    }

    Connections {
        target: Hyprland.toplevels
        function onValuesChanged() {
            root.stateRevision++;
        }
    }

    Connections {
        target: Hyprland.workspaces
        function onValuesChanged() {
            root.stateRevision++;
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            root.stateRevision++;
        }
    }

    Rectangle {
        id: indicator

        visible: root.activeId >= 0
        y: (root.height - height) / 2
        height: root.normalSize
        width: root.activeId >= 0 ? root.slotWidthOf(root.activeId) : 0
        x: root.activeId >= 0 ? root.slotX(root.activeId) : 0
        radius: height / 2
        color: Colors.primary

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
        model: root.allIds.length

        Rectangle {
            id: pill

            required property int index

            readonly property int wsId: root.allIds[index]
            readonly property bool isMagic: wsId === root.magicId
            readonly property bool active: root.isActive(wsId)

            property bool animating: true
            property real introOffset: 0

            visible: root.slotVisible(wsId)
            width: root.slotWidthOf(wsId)
            height: root.normalSize
            y: (root.height - height) / 2
            x: root.slotX(wsId)
            radius: height / 2
            color: "transparent"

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
                pill.introOffset = -(root.slotWidthOf(root.magicId) + root.gap);
                if (!instant) {
                    Qt.callLater(() => {
                        pill.animating = true;
                        pill.introOffset = 0;
                    });
                }
            }

            onVisibleChanged: {
                if (!isMagic)
                    return;
                if (visible)
                    pill.resetIntro(false);
                else
                    pill.resetIntro(true);
            }

            Component.onCompleted: {
                if (isMagic)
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
                text: pill.isMagic ? "magic" : root.roman(pill.wsId)
                color: pill.active ? Colors.on_primary : Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.normalSize * 0.72 * Settings.fontScale)
                font.bold: pill.active

                onImplicitWidthChanged: {
                    if (pill.isMagic)
                        root.magicTextWidth = implicitWidth;
                }
                Component.onCompleted: {
                    if (pill.isMagic)
                        root.magicTextWidth = implicitWidth;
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
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.activate(pill.wsId)
            }
        }
    }
}
