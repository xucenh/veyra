import QtQuick
import Quickshell
import qs.services

// One horizontal zone of the bar (left / center / right), rendered from the
// ordered widget-id list in Settings. Everything not in a zone is simply not
// instantiated (see BarWidget).
Row {
    id: root

    property string zone: "left"
    property int barHeight: 0
    property var screen: null
    // PopupHost state: which panel is open, and is the host open at all.
    property bool panelOpen: false
    property string activePanel: ""
    property bool holdActive: false

    signal activated(string id)

    // Island mode empties the bar: an empty model makes BarWidget (a Loader)
    // destroy every widget object, so nothing is kept alive behind the pill.
    readonly property var ids: Settings.dynamicIslandMode ? [] : Settings.barIds(root.zone)
    // kind -> loaded widget instance, for the popup anchors (PopupHost.anchorMap
    // needs the real item). Rebuilt whenever a delegate loads or the list moves.
    property var widgetMap: ({})

    function rebuild() {
        const m = {};
        for (let i = 0; i < rep.count; i++) {
            const d = rep.itemAt(i);
            if (d && d.widget)
                m[d.kind] = d.widget;
        }
        root.widgetMap = m;
    }

    onIdsChanged: Qt.callLater(root.rebuild)

    Repeater {
        id: rep
        model: root.ids
        onCountChanged: Qt.callLater(root.rebuild)

        delegate: BarWidget {
            required property var modelData

            kind: modelData
            barHeight: root.barHeight
            screen: root.screen
            panelOpen: root.panelOpen && root.activePanel === BarWidgets.panelOf(modelData)
            holdActive: root.holdActive
            onActivated: root.activated(kind)
            onWidgetChanged: Qt.callLater(root.rebuild)
        }
    }
}
