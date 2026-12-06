import QtQuick
import qs.services
import qs.components.Networking

// Display manager panel: drag monitor rects into place (canvas center = 0,0,
// default monitor locked to center), edit the selected one below, Save writes
// quickshell.db + live-applies through the session backend. Compositor-agnostic
// (Hyprland and niri both have one; see `services/Displays.qml`). Host content
// inside PopupHost (not a window); see PopupHost for the interface.
Item {
    id: root

    property var host: null
    property int barHeight: 36
    property bool active: false

    function focusFirst() {
        focusHolder.forceActiveFocus();
    }

    readonly property int padding: 16
    readonly property int gap: 12
    readonly property real canvasW: 1050
    readonly property real canvasH: 442
    readonly property real snapPx: 8
    // Frozen canvas fit: captured on topology change only, so dragging /
    // res / scale / rotation edits never resize rects mid-gesture. Wheel zoom adjusts.
    property real zoom: 1
    property real frozenK: 0
    property real panelK: (frozenK > 0 ? frozenK : root.fitK()) * zoom / root.rectShrink

    function refit(): void {
        frozenK = root.fitK();
        zoom = 1;
    }
    // Rects drawn smaller than fit (visual only, world coords unchanged).
    readonly property real rectShrink: 1.8

    property real contentWidth: 1092
    property real contentHeight: layout.implicitHeight + root.padding * 2

    // World (Hyprland px) bounding box over logical extents.
    function bbox(): var {
        Displays.revision;
        let minX = 0, minY = 0, maxX = 0, maxY = 0, first = true;
        for (const e of Displays.draft) {
            const l = Displays.logical(e), lw = l.w, lh = l.h;
            if (first) {
                minX = e.x;
                minY = e.y;
                maxX = e.x + lw;
                maxY = e.y + lh;
                first = false;
            } else {
                minX = Math.min(minX, e.x);
                minY = Math.min(minY, e.y);
                maxX = Math.max(maxX, e.x + lw);
                maxY = Math.max(maxY, e.y + lh);
            }
        }
        if (first)
            return { w: 800, h: 450 };
        return { w: Math.max(maxX - minX, 400), h: Math.max(maxY - minY, 225) };
    }

    function fitK(): real {
        const b = root.bbox();
        return Math.min((root.canvasW - 48) / b.w, (root.canvasH - 48) / b.h, 0.45);
    }

    // Snap a dragged rect's top-left to other rects' outer edges (canvas px rule).
    function snapMove(movingKey: string, nx: real, ny: real): var {
        Displays.revision;
        const mv = Displays.byKey(movingKey);
        if (!mv)
            return { x: nx, y: ny };
        const k = root.panelK;
        const ml = Displays.logical(mv), mlw = ml.w, mlh = ml.h;
        let sx = nx, sy = ny, dx = 1e9, dy = 1e9;
        const edgesX = [nx, nx + mlw], edgesY = [ny, ny + mlh];
        for (const o of Displays.draft) {
            if (o.key === movingKey)
                continue;
            const ol = Displays.logical(o), olw = ol.w, olh = ol.h;
            const targetsX = [o.x, o.x + olw], targetsY = [o.y, o.y + olh];
            for (const ex of edgesX) {
                for (const t of targetsX) {
                    const d = Math.abs(ex - t);
                    if (d < dx && d * k <= root.snapPx) {
                        dx = d;
                        sx = nx + (t - ex);
                    }
                }
            }
            for (const ey of edgesY) {
                for (const t of targetsY) {
                    const d = Math.abs(ey - t);
                    if (d < dy && d * k <= root.snapPx) {
                        dy = d;
                        sy = ny + (t - ey);
                    }
                }
            }
        }
        return { x: sx, y: sy };
    }

    property var sel: {
        Displays.revision;
        Displays.selectedKey;
        // Fresh copy: same object ref never emits changed, so in-place
        // mutations (setRes/setScale/move) would leave consumers stale.
        const s = Displays.selected();
        return s ? Object.assign({}, s) : null;
    }

    onActiveChanged: {
        if (root.active) {
            Displays.refresh(false);
            focusHolder.forceActiveFocus();
        } else {
            resCombo.close();
            hzCombo.close();
            scaleCombo.close();
            rotationCombo.close();
            if (Displays.dirty)
                Displays.resetDraft();
        }
    }

    // Topology (open / hotplug / reset) reassigns draft -> recapture fit.
    // In-place edits (drag/res/scale) mutate only -> sizes stay static.
    Connections {
        target: Displays
        function onDraftChanged(): void {
            if (root.active)
                root.refit();
        }
    }

    Column {
        id: layout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: root.padding
        spacing: root.gap

        Item {
            id: focusHolder
            width: parent.width
            height: 0
            focus: root.active
            Keys.onEscapePressed: root.host.dismiss()
            // Enter / keypad Enter save the current draft (same as the button;
            // a no-op save writes nothing since unchanged entries are skipped).
            Keys.onReturnPressed: Displays.saveAll()
            Keys.onEnterPressed: Displays.saveAll()
        }

        // ── Header ───────────────────────────────────────────────────────
        Row {
            width: parent.width
            spacing: 10

            TintedIcon {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(root.barHeight * 0.5)
                height: width
                path: Displays.icon
                tint: Colors.primary
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "displays"
                color: Colors.on_surface
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.46 * Settings.fontScale)
                font.bold: true
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: {
                    Displays.revision;
                    const d = Displays.byKey(Displays.defaultKey);
                    return d ? "default: " + d.name : "";
                }
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                elide: Text.ElideRight
            }
        }

        // ── Canvas (center = 0,0) ────────────────────────────────────────
        Rectangle {
            id: canvas
            width: root.canvasW
            height: root.canvasH
            radius: Radii.fixed(12)
            color: Settings.innerSurface(Colors.surface_container_low)
            clip: true

            // 0,0 crosshair
            Rectangle {
                x: parent.width / 2 - 14
                y: parent.height / 2
                width: 28
                height: 1
                color: Colors.outline_variant
            }
            Rectangle {
                x: parent.width / 2
                y: parent.height / 2 - 14
                width: 1
                height: 28
                color: Colors.outline_variant
            }
            Text {
                x: parent.width / 2 + 5
                y: parent.height / 2 + 3
                text: "0,0"
                color: Colors.outline
                font.family: Fonts.fixed
                font.pixelSize: Math.round(11 * Settings.fontScale)
            }

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    if (event.angleDelta.y === 0)
                        return;
                    const f = event.angleDelta.y > 0 ? 1.15 : 1 / 1.15;
                    root.zoom = Math.max(0.25, Math.min(4, root.zoom * f));
                }
            }

            Repeater {
                model: root.active ? Displays.draft.length : 0
                Rectangle {
                    id: rect
                    required property int index
                    property var entry: {
                        Displays.revision;
                        // Fresh copy (see sel): same ref suppresses changed,
                        // which froze delegates on in-place draft mutations.
                        const e = Displays.draft[index];
                        return e ? Object.assign({}, e) : e;
                    }
                    property real ek: root.panelK
                    property var extent: entry ? Displays.logical(entry) : null
                    property real lw: extent ? extent.w : 0
                    property real lh: extent ? extent.h : 0

                    visible: entry !== undefined
                    width: lw * ek
                    height: lh * ek
                    // Center-anchored: world center maps to canvas center,
                    // so the default monitor (center at 0,0) stays centered.
                    x: canvas.width / 2 + (entry ? entry.x + lw / 2 : 0) * ek - width / 2
                    y: canvas.height / 2 + (entry ? entry.y + lh / 2 : 0) * ek - height / 2
                    readonly property bool off: entry !== undefined && entry.enabled === false
                    radius: Radii.fixed(10)
                    color: off ? Settings.innerSurface(Colors.surface_container)
                        : entry && entry.key === Displays.selectedKey ? Colors.primary
                        : Settings.innerSurface(Colors.surface_container_high)
                    border.width: off ? 1 : (entry && entry.isDefault ? 2 : 0)
                    border.color: off ? Colors.outline : Colors.primary
                    opacity: off ? 0.55 : 1

                    Behavior on color {
                        enabled: Settings.animationsEnabled
                        ColorAnimation { duration: 150 }
                    }

                    Column {
                        anchors.centerIn: parent
                        width: parent.width - 12
                        spacing: 2

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: rect.entry ? rect.entry.name : ""
                            color: rect.off ? Colors.on_surface
                                : rect.entry && rect.entry.key === Displays.selectedKey ? Colors.on_primary
                                : Colors.on_surface
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(Math.max(11, root.barHeight * 0.32) * Settings.fontScale)
                            font.bold: true
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: rect.entry ? rect.entry.width + "x" + rect.entry.height + " · " + Displays.fmtHz(rect.entry.refresh) + "hz" : ""
                            color: rect.off ? Colors.on_surface_variant
                                : rect.entry && rect.entry.key === Displays.selectedKey ? Colors.on_primary
                                : Colors.on_surface_variant
                            font.family: Fonts.fixed
                            font.pixelSize: Math.round(11 * Settings.fontScale)
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            visible: rect.entry && (rect.entry.isDefault || rect.off)
                            horizontalAlignment: Text.AlignHCenter
                            text: rect.off ? "off" : "default"
                            color: rect.off ? Colors.on_surface_variant
                                : rect.entry && rect.entry.key === Displays.selectedKey ? Colors.on_primary
                                : Colors.primary
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(11 * Settings.fontScale)
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: rect.entry && rect.entry.isDefault ? Qt.ArrowCursor : Qt.PointingHandCursor
                        property real grabDX: 0
                        property real grabDY: 0
                        onPressed: mouse => {
                            if (!rect.entry)
                                return;
                            Displays.select(rect.entry.key);
                            const p = rect.mapToItem(canvas, mouse.x, mouse.y);
                            grabDX = p.x - rect.x;
                            grabDY = p.y - rect.y;
                        }
                        onPositionChanged: mouse => {
                            // A disabled display stays draggable so the user can
                            // position it before turning it back on; only the
                            // default monitor is locked to the center.
                            if (!pressed || !rect.entry || rect.entry.isDefault)
                                return;
                            const p = rect.mapToItem(canvas, mouse.x, mouse.y);
                            const nx = (p.x - grabDX - canvas.width / 2 + rect.width / 2) / rect.ek - rect.lw / 2;
                            const ny = (p.y - grabDY - canvas.height / 2 + rect.height / 2) / rect.ek - rect.lh / 2;
                            const s = root.snapMove(rect.entry.key, nx, ny);
                            Displays.moveMonitor(rect.entry.key, s.x, s.y);
                        }
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: Displays.draft.length === 0
                text: Displays.ready ? "no monitors found" : "reading monitors…"
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(root.barHeight * 0.4 * Settings.fontScale)
            }
        }

        // ── Options for the selection ────────────────────────────────────
        Column {
            width: parent.width
            spacing: root.gap
            visible: root.sel !== null
            // Above the position/buttons rows so open dropdowns paint over them.
            z: 10

            Row {
                width: parent.width
                spacing: root.gap

                QsComboBox {
                    id: resCombo
                    width: (parent.width - root.gap * 3) / 4
                    barHeight: root.barHeight
                    label: "resolution"
                    mono: true
                    dropUp: true
                    maxRows: 5
                    options: root.sel ? root.sel.resList : []
                    fallbackText: root.sel ? root.sel.width + "x" + root.sel.height : ""
                    targetIndex: root.sel ? options.indexOf(root.sel.width + "x" + root.sel.height) : -1
                    onActivated: i => Displays.setRes(root.sel.key, options[i])
                }

                QsComboBox {
                    id: hzCombo
                    width: (parent.width - root.gap * 3) / 4
                    barHeight: root.barHeight
                    label: "refresh rate"
                    mono: true
                    dropUp: true
                    maxRows: 5
                    options: root.sel ? root.sel.hzList.map(h => h + " hz") : []
                    fallbackText: root.sel ? Displays.fmtHz(root.sel.refresh) + " hz" : ""
                    targetIndex: root.sel ? options.indexOf(Displays.fmtHz(root.sel.refresh) + " hz") : -1
                    onActivated: i => Displays.setHz(root.sel.key, parseFloat(options[i]))
                }

                QsComboBox {
                    id: scaleCombo
                    width: (parent.width - root.gap * 3) / 4
                    barHeight: root.barHeight
                    label: "scale"
                    mono: true
                    dropUp: true
                    maxRows: 5
                    options: root.sel ? root.sel.scaleList.map(s => s + "×") : []
                    fallbackText: root.sel ? Number(root.sel.scale).toFixed(2) + "×" : ""
                    targetIndex: root.sel ? options.indexOf(Number(root.sel.scale).toFixed(2) + "×") : -1
                    onActivated: i => Displays.setScale(root.sel.key, parseFloat(options[i]))
                }

                QsComboBox {
                    id: rotationCombo
                    width: (parent.width - root.gap * 3) / 4
                    barHeight: root.barHeight
                    label: "rotation"
                    mono: true
                    dropUp: true
                    maxRows: 5
                    options: Displays.rotationSteps.map(t => Displays.rotationLabel(t))
                    fallbackText: root.sel ? Displays.rotationLabel(root.sel.transform) : ""
                    targetIndex: root.sel
                        ? Displays.rotationSteps.indexOf(Number(root.sel.transform) || 0) : -1
                    onActivated: i => Displays.setTransform(root.sel.key, Displays.rotationSteps[i])
                }
            }

            Row {
                width: parent.width
                spacing: root.gap

                // Display power: ONE switch for the selected display, left of
                // the position readout. A disabled display stays in the canvas
                // (dimmed) and this same switch turns it back on.
                ToggleSwitch {
                    id: powerToggle
                    anchors.verticalCenter: parent.verticalCenter
                    barHeight: root.barHeight
                    enabled: root.sel !== null && root.offReason === ""
                    checked: root.sel !== null && root.sel.enabled !== false
                    onToggled: {
                        if (root.sel)
                            Displays.toggleEnabled(root.sel.key);
                        // ToggleSwitch flips its own `checked`, which drops the
                        // binding above; re-arm it so a failed or async
                        // compositor change still settles on the real state.
                        powerToggle.checked = Qt.binding(() =>
                            root.sel !== null && root.sel.enabled !== false);
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.sel ? ("position  " + root.sel.x + "x" + root.sel.y
                        + (root.sel.isDefault ? "  (centered)" : "")
                        + (root.sel.enabled === false ? "  ·  off" : "")) : ""
                    color: Colors.on_surface_variant
                    font.family: Fonts.fixed
                    font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.offReason !== ""
                    width: Math.min(implicitWidth, 300)
                    text: root.offReason
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                    elide: Text.ElideRight
                }

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, parent.width - x - defaultCheck.width - buttonsRow.width - root.gap * 2)
                    height: 1
                }

                CheckRow {
                    id: defaultCheck
                    anchors.verticalCenter: parent.verticalCenter
                    barHeight: root.barHeight
                    label: "default"
                    enabled: root.sel !== null && root.sel.enabled !== false
                    checked: root.sel ? root.sel.isDefault : false
                    onToggled: {
                        if (root.sel && !root.sel.isDefault)
                            Displays.setDefault(root.sel.key);
                    }
                }

                Row {
                    id: buttonsRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    ActionButton {
                        barHeight: root.barHeight
                        label: "reset"
                        onActivated: Displays.resetDraft()
                    }
                    ActionButton {
                        barHeight: root.barHeight
                        label: "cancel"
                        onActivated: {
                            Displays.resetDraft();
                            root.host.close();
                        }
                    }
                    ActionButton {
                        barHeight: root.barHeight
                        label: "save"
                        accent: true
                        onActivated: Displays.saveAll()
                    }
                }
            }
        }
    }

    // Read-only view of why the selected display cannot be turned off.
    readonly property string offReason: {
        Displays.revision;
        return root.sel ? Displays.offReason(root.sel.key) : "";
    }
}
