import QtQuick
import Quickshell
import qs.services

// One bar widget, loaded ON DEMAND from services/BarWidgets.qml. The Loader is
// the lifecycle: removing this widget from every zone destroys the delegate,
// which destroys the Loader and therefore the widget object itself (its timers,
// models, image providers and bindings go with it). Adding it back loads the
// QML again — nothing is kept alive while disabled.
Item {
    id: root

    property string kind: ""
    property int barHeight: 0
    property var screen: null
    // PopupHost state for this widget's panel (only widgets with a panel).
    property bool panelOpen: false
    // Taskbar-only: hold the focus pill while a popup owns the keyboard.
    property bool holdActive: false

    signal activated()

    readonly property var widget: loader.item
    implicitWidth: loader.item ? loader.item.implicitWidth : 0
    implicitHeight: loader.item ? loader.item.implicitHeight : 0
    width: implicitWidth
    height: implicitHeight

    Loader {
        id: loader
        anchors.fill: parent
        onLoaded: root.bindItem(item)
    }

    property bool ready: false

    onKindChanged: if (root.ready) root.reload()
    Component.onCompleted: {
        root.ready = true;
        root.reload();
    }

    // Widgets declare `barHeight` as a REQUIRED property, so it has to be set at
    // creation time (setSource's initial properties), never afterwards.
    function reload() {
        const file = BarWidgets.fileOf(root.kind);
        if (file === "") {
            loader.setSource("");
            return;
        }
        loader.setSource(Qt.resolvedUrl(file),
            { barHeight: root.barHeight > 0 ? root.barHeight : 36 });
    }

    // Same contract for every widget: the shared bar properties are bound (not
    // assigned once) exactly when the registry says the widget declares them —
    // never a dynamic property. `clicked` is routed to the zone, which asks
    // PopupHost for the panel.
    function bindItem(w) {
        if (!w)
            return;
        w.barHeight = Qt.binding(() => root.barHeight);
        if (BarWidgets.hasScreen(root.kind))
            w.screen = Qt.binding(() => root.screen);
        if (BarWidgets.hasOpen(root.kind))
            w.open = Qt.binding(() => root.panelOpen);
        if (BarWidgets.hasHold(root.kind))
            w.holdActive = Qt.binding(() => root.holdActive);
        if (BarWidgets.panelOf(root.kind) !== "")
            w.clicked.connect(() => root.activated());
    }
}
