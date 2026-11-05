import QtQuick
import qs.services

// One drop target in the bar layout editor: a titled, rounded box holding the
// chips of a single bar zone (or of the hidden widgets). Sizes itself from its
// chips and forwards every chip interaction to BarEditor.
Rectangle {
    id: root

    property string zone: "left"
    property string title: ""
    property var list: []
    property real minHeight: 140
    property real titleSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
    // BarEditor, untyped (it exposes dragging + the drop/menu handlers).
    property var editor: null
    property Item ghostItem: null
    // Drop preview: bar editor says "this box, at this index" while dragging.
    property bool showDrop: false
    property int dropIndex: -1

    readonly property alias chips: chipsCol

    // Where the insert line goes, in chip-column coordinates: above chip
    // `dropIndex`, after the last chip when the index is -1/out of range.
    // Reads every chip's y and the column height, so a reorder re-evaluates it.
    readonly property real dropY: {
        const kids = [];
        for (let i = 0; i < chipsCol.children.length; i++) {
            const c = chipsCol.children[i];
            if (c.kind !== undefined)
                kids.push(c);
        }
        void chipsCol.implicitHeight;
        if (kids.length === 0)
            return 0;
        if (dropIndex < 0 || dropIndex >= kids.length) {
            const last = kids[kids.length - 1];
            return last.y + last.height + 2;
        }
        return Math.max(0, kids[dropIndex].y - 2);
    }

    height: Math.max(root.minHeight, chipsCol.implicitHeight + 34)
    radius: Radii.fixed(20)
    color: Settings.innerSurface(Colors.surface_container_low)
    border.width: Settings.border
    border.color: Settings.borderColor

    // Thin accent line: exactly where the widget lands if the mouse is
    // released now. Sits above the chips, below nothing else.
    Rectangle {
        visible: root.showDrop
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        y: chipsCol.y + root.dropY
        height: Math.max(2, Math.round(Settings.barHeight * 0.07))
        radius: Radii.fixed(height)
        color: Colors.primary
        z: 2
    }

    Text {
        id: boxTitle
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: 8
        anchors.leftMargin: 12
        text: root.title
        color: Colors.on_surface_variant
        font.family: Fonts.regular
        font.pixelSize: root.titleSize
        font.bold: true
    }

    Column {
        id: chipsCol
        anchors.top: boxTitle.bottom
        anchors.topMargin: 6
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        spacing: 4

        Repeater {
            model: root.list

            delegate: BarChip {
                required property var modelData

                width: chipsCol.width
                kind: modelData
                editor: root.editor
                ghost: root.ghostItem
                onDragStarted: (kind, w, h, x, y) => root.editor.startDrag(kind, w, h, x, y)
                onDragMoved: (kind, x, y) => root.editor.previewDrop(kind, x, y)
                onDragEnded: (kind, x, y) => root.editor.endDrag(kind, x, y)
                onMenuRequested: (kind, x, y) => root.editor.showMenu(kind, x, y)
            }
        }
    }
}
