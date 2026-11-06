import QtQuick
import Quickshell
import qs.services

// Custom DBusMenu renderer for the system tray.
//
// Two TrayMenuView instances alternate. The outgoing level stays rendered
// while it fades/scales out, exactly like PopupHost crossfades panels, and the
// incoming level fades/scales in while the card's width/height ease to its
// size. Submenus are still shown IN PLACE (DMS behavior), not as cascading
// xdg popups.
Item {
    id: root

    property var trayItem: null

    signal closeRequested()
    signal actionTriggered()
    signal ready()

    readonly property var menuHandle: root.trayItem ? root.trayItem.menu : null

    property var stack: []
    readonly property var topEntry: root.stack.length > 0 ? root.stack[root.stack.length - 1] : null
    readonly property bool atRoot: root.stack.length === 0
    readonly property var currentHandle: root.atRoot ? root.menuHandle : root.topEntry

    property bool showingA: true
    property bool started: false
    property bool readyEmitted: false
    property var fadingView: null
    property var pendingView: null
    property int transitionSeq: 0

    readonly property var activeView: root.showingA ? viewA : viewB

    implicitWidth: root.activeView ? root.activeView.implicitWidth : 200
    implicitHeight: root.activeView ? root.activeView.implicitHeight : 40

    width: parent ? parent.width : implicitWidth
    height: parent ? parent.height : implicitHeight

    focus: true

    function focusMenu() {
        root.forceActiveFocus();
    }

    function resetMenu() {
        root.stack = [];
    }

    function pushSubMenu(entry) {
        if (!entry || !entry.hasChildren)
            return;
        root.stack = root.stack.concat([entry]);
    }

    function goBack() {
        if (root.stack.length === 0)
            return;
        root.stack = root.stack.slice(0, -1);
    }

    function syncView() {
        if (!root.trayItem || !root.currentHandle) {
            root.cancelPending();
            return;
        }

        const handle = root.currentHandle;
        const showBack = root.stack.length > 0;

        if (!root.started) {
            const first = viewA;
            first.animateTransitions = false;
            first.menuHandle = handle;
            first.showBack = showBack;
            first.visible = true;
            first.enabled = true;
            first.opacity = 1;
            first.scale = 1;
            first.y = 0;
            first.animateTransitions = true;
            root.showingA = true;
            root.started = true;
            return;
        }

        if (root.activeView.menuHandle === handle && root.activeView.showBack === showBack) {
            // A rapid push+Back can land here before the pending transition
            // callback ran. Cancel it and discard the prepared view.
            root.cancelPending();
            return;
        }

        root.transitionTo(handle, showBack);
    }

    function cancelPending() {
        root.transitionSeq++;
        const view = root.pendingView;
        root.pendingView = null;
        if (!view || view === root.activeView)
            return;
        view.animateTransitions = false;
        view.visible = false;
        view.enabled = true;
        view.menuHandle = null;
        view.opacity = 1;
        view.scale = 1;
        view.y = 0;
        view.animateTransitions = true;
    }

    function transitionTo(handle, showBack) {
        root.cancelPending();
        root.finalizeFade();
        const seq = ++root.transitionSeq;

        const old = root.activeView;
        const next = root.showingA ? viewB : viewA;
        root.pendingView = next;

        // Prepare the incoming view while it is invisible. Setting values
        // with its Behaviors disabled avoids animating from its old content
        // or flashing before the new level has laid out.
        next.visible = false;
        next.animateTransitions = false;
        next.menuHandle = handle;
        next.showBack = showBack;
        next.enabled = true;
        next.opacity = 0;
        next.scale = 0.985;
        next.y = 6;
        next.visible = true;

        // One tick for the incoming opener/layout before taking over the
        // active slot. Root-menu switches additionally wait for the new
        // handle's rows so the card does not morph to an empty 40px shell and
        // then grow when the DBusMenu reply arrives. If another transition
        // starts first, its seq wins and this callback is discarded.
        Qt.callLater(() => root.commitTransition(seq, old, next, handle, showBack, 0));
    }

    function commitTransition(seq, old, next, handle, showBack, tries) {
        if (seq !== root.transitionSeq || next.menuHandle !== handle)
            return;

        if (!showBack && next.entries.length === 0 && tries < 12) {
            Qt.callLater(() => root.commitTransition(seq, old, next, handle, showBack, tries + 1));
            return;
        }

        root.pendingView = null;

        // Flip the active slot: the host reads activeView.implicitWidth/
        // Height, so its card target eases toward the incoming level.
        root.showingA = !root.showingA;

        old.opacity = 0;
        old.scale = 0.985;
        old.y = -4;
        old.enabled = false;

        next.animateTransitions = true;
        // One more tick so the Behavior is enabled before the targets
        // change; otherwise the incoming view can snap instead of fade.
        Qt.callLater(() => {
            if (root.activeView !== next)
                return;
            next.opacity = 1;
            next.scale = 1;
            next.y = 0;
        });

        root.fadingView = old;
        fadeTimer.restart();
    }

    function finalizeFade() {
        fadeTimer.stop();
        const view = root.fadingView;
        if (!view)
            return;
        view.animateTransitions = false;
        view.visible = false;
        view.enabled = true;
        view.menuHandle = null;
        view.opacity = 1;
        view.scale = 1;
        view.y = 0;
        view.animateTransitions = true;
        root.fadingView = null;
    }

    function armReady() {
        if (root.readyEmitted)
            return;
        // Debounce children updates and let one frame lay the Column out.
        // This is the fix for the card first appearing shorter and then
        // growing a few pixels after the popup maps.
        readySettle.restart();
    }

    function emitReady() {
        if (root.readyEmitted)
            return;
        root.readyEmitted = true;
        readyFallback.stop();
        root.ready();
    }

    function handleViewLoaded(view) {
        if (root.readyEmitted || view !== root.activeView)
            return;
        if (view.entries.length > 0)
            root.armReady();
    }

    onTrayItemChanged: {
        root.stack = [];
        root.readyEmitted = false;
        if (root.trayItem) {
            readyFallback.restart();
            root.syncView();
        }
    }

    onMenuHandleChanged: {
        root.stack = [];
        root.readyEmitted = false;
        if (root.trayItem) {
            readyFallback.restart();
            root.syncView();
        }
    }

    onCurrentHandleChanged: root.syncView()

    onStackChanged: {
        Qt.callLater(() => {
            if (flickable)
                flickable.contentY = 0;
        });
    }

    Timer {
        id: fadeTimer
        interval: Settings.animationsEnabled ? 220 : 0
        repeat: false
        onTriggered: root.finalizeFade()
    }

    Timer {
        id: readySettle
        interval: 16
        repeat: false
        onTriggered: root.emitReady()
    }

    // A menu can legitimately be empty, or a slow client may never emit a
    // children update promptly. Show it rather than blocking forever.
    Timer {
        id: readyFallback
        interval: 250
        repeat: false
        onTriggered: root.emitReady()
    }

    Keys.onEscapePressed: {
        if (root.stack.length > 0)
            root.goBack();
        else
            root.closeRequested();
    }

    Keys.onLeftPressed: event => {
        if (root.stack.length > 0) {
            root.goBack();
            event.accepted = true;
        }
    }

    Flickable {
        id: flickable
        anchors.fill: parent
        contentWidth: width
        contentHeight: viewHost.height
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        interactive: contentHeight > height

        Item {
            id: viewHost
            width: flickable.width
            height: Math.max(viewA.visible ? viewA.implicitHeight : 0,
                viewB.visible ? viewB.implicitHeight : 0)

            TrayMenuView {
                id: viewA
                width: viewHost.width
                visible: false
                z: root.activeView === viewA ? 2 : 1
                onActionTriggered: root.actionTriggered()
                onSubMenuRequested: entry => root.pushSubMenu(entry)
                onBackRequested: root.goBack()
                onLoaded: root.handleViewLoaded(viewA)
            }

            TrayMenuView {
                id: viewB
                width: viewHost.width
                visible: false
                z: root.activeView === viewB ? 2 : 1
                onActionTriggered: root.actionTriggered()
                onSubMenuRequested: entry => root.pushSubMenu(entry)
                onBackRequested: root.goBack()
                onLoaded: root.handleViewLoaded(viewB)
            }
        }
    }
}
