import QtQuick
import Quickshell
import qs.services

// Bar layout editor: three zone boxes (left / center / right) plus a box with
// the widgets that are NOT on the bar. Drag a chip into another box to move it,
// or right-click it for the same actions. The bar renders straight from
// Settings.barLeft/barCenter/barRight, and a widget that is not in one of them
// is never instantiated (see components/Bar/BarWidget.qml), so "hidden" really
// means unloaded from memory.
//
// `layout` names the zone arrays it renders (null = Settings' own bar). The
// settings window's bar tab leaves it null; a profile editor passes the
// profile's stored layout and handles `moveRequested` (a widget that is not in
// any zone is hidden).
Item {
    id: root

    readonly property var zones: ["left", "center", "right"]
    // { left: [], center: [], right: [] } or null for the live bar.
    property var layout: null
    readonly property var hiddenIds: BarWidgets.ids.filter(id => !root.enabledId(id))
    readonly property int gap: 10
    readonly property int chipHeight: Math.round(Settings.barHeight * 1.1)
    readonly property real smallSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)

    // Emitted instead of writing the bar directly: the owner decides whether the
    // move goes to Settings (bar tab) or to a profile row (profile editor).
    signal moveRequested(string kind, string zone, int index)

    property string dragging: ""
    property string menuKind: ""
    // Live drop target while dragging (drives the indicator line).
    property string dropZone: ""
    property int dropIndex: -1
    property real menuX: 0
    property real menuY: 0

    implicitHeight: body.implicitHeight

    function ids(zone) {
        if (root.layout)
            return root.layout[zone] || [];
        return Settings.barIds(zone);
    }

    function zoneOf(id) {
        for (const z of root.zones)
            if (root.ids(z).indexOf(id) >= 0)
                return z;
        return "";
    }

    function enabledId(id) { return root.zoneOf(id) !== ""; }

    function commit(kind, zone, index) {
        root.moveRequested(kind, zone, index);
    }

    function boxFor(zone) {
        return zone === "left" ? leftBox
            : zone === "center" ? centerBox
            : zone === "right" ? rightBox : hiddenBox;
    }

    // Insertion index under `y` (box-local), -1 = append.
    function indexAt(zone, y) {
        const col = boxFor(zone).chips;
        let i = 0;
        for (let k = 0; k < col.children.length; k++) {
            const c = col.children[k];
            if (c.kind === undefined)
                continue;
            if (y < c.y + c.height / 2)
                return i;
            i++;
        }
        return -1;
    }

    function hitTest(p) {
        for (const z of root.zones.concat([""])) {
            const box = boxFor(z);
            const local = box.mapFromItem(root, p.x, p.y);
            if (local.x >= 0 && local.x <= box.width
                    && local.y >= 0 && local.y <= box.height)
                return { zone: z, y: local.y };
        }
        return null;
    }

    // Resolve a pointer position to { zone, index } (index -1 = append).
    // `index` is the insertion index in the POST-removal list (what barMove
    // needs); `raw` is the same position in the CURRENT list, which still
    // contains the dragged chip — that is what the preview line must use,
    // otherwise dragging a chip downwards showed the line one row too high
    // ("above B" while the drop landed below B).
    function resolveDrop(kind, x, y) {
        const hit = root.hitTest({ x: x, y: y });
        if (!hit)
            return null;
        // The hidden box has no meaningful order: always append. Inside a zone,
        // dropping below the dragged chip must not count that chip twice.
        const raw = hit.zone === "" ? -1 : indexAt(hit.zone, hit.y);
        let index = raw;
        if (index >= 0) {
            const from = root.ids(hit.zone).indexOf(kind);
            if (from >= 0 && from < index)
                index--;
        }
        return { zone: hit.zone, index: index, raw: raw };
    }

    function previewDrop(kind, x, y) {
        const d = root.resolveDrop(kind, x, y);
        root.dropZone = d ? d.zone : "";
        // Raw index: the chips on screen still include the dragged one.
        root.dropIndex = d ? d.raw : -1;
    }

    function startDrag(kind, w, h, x, y) {
        root.menuKind = "";
        root.dropZone = "";
        root.dropIndex = -1;
        root.dragging = kind;
        ghost.width = w;
        ghost.height = h;
        // Parked under the pointer; QQuickDrag then applies pointer deltas.
        ghost.x = x - w / 2;
        ghost.y = y - h / 2;
        ghost.text = BarWidgets.nameOf(kind);
    }

    function endDrag(kind, x, y) {
        // Only a real left-button drag finishes here: a right-click release
        // must not move the chip that opened the menu.
        const wasDragging = root.dragging === kind && kind !== "";
        root.dragging = "";
        root.dropZone = "";
        root.dropIndex = -1;
        if (!wasDragging || x < 0 || y < 0)
            return;
        const target = root.resolveDrop(kind, x, y);
        if (target)
            root.commit(kind, target.zone, target.index);
    }

    function showMenu(kind, x, y) {
        root.menuKind = kind;
        root.menuX = Math.max(0, Math.min(x, root.width - menu.width));
        root.menuY = Math.max(0, Math.min(y, root.height - menu.height));
    }

    function menuActions(kind) {
        if (kind === "")
            return [];
        const zone = root.zoneOf(kind);
        const out = [];
        for (const z of root.zones)
            if (z !== zone)
                out.push({ label: (zone === "" ? "add to " : "move to ") + z, zone: z });
        if (zone !== "")
            out.push({ label: "hide from bar", zone: "" });
        return out;
    }

    Column {
        id: body
        width: parent.width
        spacing: root.gap

        Text {
            width: parent.width
            text: "drag a widget between zones, or right-click it for the same actions. hidden widgets are unloaded from the bar (no QML object, no timers, no bindings) — dragging one back loads it again"
            color: Colors.on_surface_variant
            font.family: Fonts.regular
            font.pixelSize: root.smallSize
            wrapMode: Text.WordWrap
        }

        Row {
            id: zoneRow
            width: parent.width
            spacing: root.gap

            BarZoneBox {
                id: leftBox
                zone: "left"
                title: "left"
                width: (zoneRow.width - root.gap * 2) / 3
                list: root.ids("left")
                editor: root
                ghostItem: ghost
                showDrop: root.dragging !== "" && root.dropZone === "left"
                dropIndex: root.dropIndex
            }
            BarZoneBox {
                id: centerBox
                zone: "center"
                title: "center"
                width: (zoneRow.width - root.gap * 2) / 3
                list: root.ids("center")
                editor: root
                ghostItem: ghost
                showDrop: root.dragging !== "" && root.dropZone === "center"
                dropIndex: root.dropIndex
            }
            BarZoneBox {
                id: rightBox
                zone: "right"
                title: "right"
                width: (zoneRow.width - root.gap * 2) / 3
                list: root.ids("right")
                editor: root
                ghostItem: ghost
                showDrop: root.dragging !== "" && root.dropZone === "right"
                dropIndex: root.dropIndex
            }
        }

        BarZoneBox {
            id: hiddenBox
            zone: ""
            title: "hidden"
            width: parent.width
            minHeight: 60
            list: root.hiddenIds
            editor: root
            ghostItem: ghost
            showDrop: root.dragging !== "" && root.dropZone === ""
            dropIndex: root.dropIndex
        }
    }

    // Drag preview, parented to the editor root so it floats over the boxes.
    Rectangle {
        id: ghost
        property string text: ""
        visible: root.dragging !== ""
        width: 160
        height: root.chipHeight
        radius: Radii.pill(height)
        color: Colors.primary
        opacity: 0.9
        z: 20

        Text {
            anchors.centerIn: parent
            text: ghost.text
            color: Colors.on_primary
            font.family: Fonts.regular
            font.pixelSize: Math.round(Settings.barHeight * 0.34 * Settings.fontScale)
        }
    }

    // ── right-click menu ─────────────────────────────────────────────────
    MouseArea {
        anchors.fill: parent
        visible: root.menuKind !== ""
        z: 9
        onClicked: root.menuKind = ""
    }

    Rectangle {
        id: menu
        visible: root.menuKind !== ""
        x: root.menuX
        y: root.menuY
        width: Math.round(Settings.barHeight * 4.4)
        height: menuCol.implicitHeight + 12
        radius: Radii.fixed(16)
        color: Settings.innerSurface(Colors.surface_container_high)
        border.width: Settings.border
        border.color: Settings.borderColor
        z: 10

        Column {
            id: menuCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 6
            spacing: 2

            Repeater {
                model: root.menuActions(root.menuKind)

                delegate: Rectangle {
                    required property var modelData

                    width: menuCol.width
                    height: Math.round(Settings.barHeight * 0.95)
                    radius: Radii.pill(height)
                    color: menuHover.containsMouse ? Colors.primary : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: parent.modelData.label
                        color: menuHover.containsMouse ? Colors.on_primary : Colors.on_surface
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                    }

                    MouseArea {
                        id: menuHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.commit(root.menuKind, modelData.zone, -1);
                            root.menuKind = "";
                        }
                    }
                }
            }
        }
    }
}
