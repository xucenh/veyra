import QtQuick
import Quickshell
import qs.services

// Flattened tree over Mullvad.relays: country > city > hostname. Rows are a
// plain array rebuilt from `expanded` (a key set), so expanding never touches
// the model itself. Clicking a row selects that level; the chevron only
// expands/collapses, so a country can be chosen without drilling into it.
Item {
    id: root

    required property int barHeight
    property var relays: []
    property string country: ""
    property string city: ""
    property string host: ""

    signal picked(string country, string city, string host)

    // Keys: "cc" (country open) and "cc/city" (city open). Reassigned on every
    // toggle so the `rows` binding re-evaluates.
    property var expanded: ({})

    readonly property int rowHeight: Math.round(barHeight * 0.86)
    readonly property int maxRows: 9
    readonly property var rows: root.buildRows()
    implicitHeight: Math.min(root.rows.length, root.maxRows) * root.rowHeight

    function isOpen(key) {
        return root.expanded[key] === true;
    }

    function toggle(key) {
        const next = Object.assign({}, root.expanded);
        if (next[key])
            delete next[key];
        else
            next[key] = true;
        root.expanded = next;
    }

    // Open the branches of the current constraint so the checked row is
    // visible without drilling down by hand.
    function revealSelection() {
        if (root.country === "")
            return;
        if (root.isOpen(root.country)
                && (root.city === "" || root.isOpen(root.country + "/" + root.city)))
            return;
        const next = Object.assign({}, root.expanded);
        next[root.country] = true;
        if (root.city !== "")
            next[root.country + "/" + root.city] = true;
        root.expanded = next;
    }

    onRelaysChanged: root.revealSelection()
    onCountryChanged: root.revealSelection()
    onCityChanged: root.revealSelection()

    function buildRows() {
        const out = [{ kind: "any", key: "", depth: 0, label: "any location" }];
        for (const c of root.relays) {
            const open = root.isOpen(c.code);
            out.push({
                kind: "country",
                key: c.code,
                depth: 0,
                label: c.name,
                country: c.code,
                open: open,
                count: c.cities.length
            });
            if (!open)
                continue;
            for (const ct of c.cities) {
                const ckey = c.code + "/" + ct.code;
                const copen = root.isOpen(ckey);
                out.push({
                    kind: "city",
                    key: ckey,
                    depth: 1,
                    label: ct.name,
                    country: c.code,
                    city: ct.code,
                    open: copen,
                    count: ct.hosts.length
                });
                if (!copen)
                    continue;
                for (const h of ct.hosts)
                    out.push({
                        kind: "host",
                        key: ckey + "/" + h,
                        depth: 2,
                        label: h,
                        country: c.code,
                        city: ct.code,
                        host: h
                    });
            }
        }
        return out;
    }

    // A row is selected when it is the deepest level of the current
    // constraint: country alone, country+city, or a specific hostname.
    function isSelected(row) {
        if (row.kind === "any")
            return root.country === "";
        if (row.country !== root.country)
            return false;
        if (row.kind === "country")
            return root.city === "";
        if (row.city !== root.city)
            return false;
        if (row.kind === "city")
            return root.host === "";
        return row.host === root.host;
    }

    ListView {
        id: view
        anchors.fill: parent
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        // ScriptModel, not the raw array: a new array would reset the model and
        // snap the view back to the top on every expand/collapse.
        model: rowModel
        spacing: 1
        interactive: contentHeight > height

        ScriptModel {
            id: rowModel
            values: root.rows
        }

        delegate: Rectangle {
            id: row
            required property var modelData

            width: view.width
            height: root.rowHeight
            radius: Radii.pill(height)
            color: root.isSelected(row.modelData) ? Colors.primary
                : rowHover.containsMouse || chevron.hovered
                    ? Settings.innerSurface(Colors.surface_container_high)
                    : "transparent"

            readonly property bool hasChildren: row.modelData.kind === "country"
                || row.modelData.kind === "city"
            readonly property bool selected: root.isSelected(row.modelData)

            MouseArea {
                id: rowHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    const r = row.modelData;
                    root.picked(r.country || "", r.city || "", r.host || "");
                    if (row.hasChildren && !root.isOpen(r.key))
                        root.toggle(r.key);
                }
            }

            IconButton {
                id: chevron
                anchors.left: parent.left
                anchors.leftMargin: 2 + row.modelData.depth * 14
                anchors.verticalCenter: parent.verticalCenter
                visible: row.hasChildren
                barHeight: root.barHeight
                sizeFactor: 0.9
                glyph: row.modelData.open ? "\u{f0140}" : "\u{f0142}"
                tint: row.selected ? Colors.on_primary : Colors.on_surface_variant
                hoverColor: row.selected
                    ? Qt.rgba(Colors.on_primary.r, Colors.on_primary.g, Colors.on_primary.b, 0.12)
                    : Settings.innerSurface(Colors.surface_container_highest)
                onActivated: root.toggle(row.modelData.key)
            }

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 2 + row.modelData.depth * 14
                    + (row.hasChildren ? Math.round(root.barHeight * 0.63) : 8)
                anchors.right: tail.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: row.modelData.label
                color: row.selected ? Colors.on_primary : Colors.on_surface
                font.family: row.modelData.kind === "host" ? Fonts.fixed : Fonts.regular
                font.pixelSize: Math.round(root.barHeight
                    * (row.modelData.kind === "host" ? 0.32 : 0.38) * Settings.fontScale)
                font.bold: row.selected
                elide: Text.ElideRight
            }

            Row {
                id: tail
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: (row.modelData.count || 0) > 0
                    text: row.modelData.count || 0
                    color: row.selected ? Colors.on_primary : Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
                    opacity: 0.7
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: row.selected
                    text: "\u{f012c}"
                    color: Colors.on_primary
                    font.family: Fonts.icons
                    font.pixelSize: Math.round(root.barHeight * 0.32 * Settings.fontScale)
                }
            }
        }
    }
}
