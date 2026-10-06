import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.services
import qs.components.Popups

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    // true = floating island (inset margins, no reserved space);
    // false = stuck to the top edge (current behavior).
    property bool floating: true

    anchors {
        top: true
        left: true
        right: true
    }
    margins {
        top: floating ? 3 : 0
        left: floating ? 100 : 0
        right: floating ? 100 : 0
    }

    implicitHeight: 36
    color: floating ? "transparent" : Colors.background
    // Render above normal windows (default Top layer); tiled windows still
    // avoid the bar via exclusiveZone.
    aboveWindows: true
    // Layer-shell exclusion only extends from the screen edge, so a floating
    // bar still reserves its full height + top gap; side margins stay visual.
    exclusiveZone: implicitHeight

    readonly property var hyprMonitor: screen ? Hyprland.monitorFor(screen) : null

    Rectangle {
        id: background
        anchors.fill: parent
        color: Colors.surface
        radius: floating ? height / 2 : 0

        // Right-click on empty bar space opens the control center under the
        // cursor. The click x is window-local (background fills the window),
        // matching PopupBase.openAt(x); IPC toggles still land bar-centered.
        // Declared before the bar items so their MouseAreas sit on top & win.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onClicked: mouse => {
                if (controlCenterPanel.isOpen)
                    controlCenterPanel.close();
                else
                    controlCenterPanel.openAt(mouse.x);
            }
        }
    }

    Row {
        id: leftZone
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8

        Workspaces {
            id: workspaces
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
            monitor: bar.hyprMonitor
        }

        MediaTray {
            id: mediaTray
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
            open: mediaPanel.isOpen
            onClicked: mediaPanel.toggle()
        }
    }

    Row {
        id: centerZone
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1

        Clock {
            id: clock
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
            onClicked: calendarPanel.toggle()
        }

        NotificationIcon {
            id: notificationIcon
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
            open: notificationPanel.isOpen
            onClicked: notificationPanel.toggle()
        }
    }

    Row {
        id: rightZone
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        layoutDirection: Qt.RightToLeft
        spacing: 1

        Battery {
            id: battery
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
            open: powerPanel.isOpen
            onClicked: powerPanel.toggle()
        }

        NetworkTray {
            id: networkTray
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
            onClicked: networkPanel.toggle()
        }

        BluetoothTray {
            id: bluetoothTray
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
            onClicked: bluetoothPanel.toggle()
        }

        KeyboardTray {
            id: keyboardTray
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
        }

        TrayIcon {
            id: trayIcon
            anchors.verticalCenter: parent.verticalCenter
            barHeight: bar.height
            open: trayPanel.isOpen
            onClicked: trayPanel.toggle()
        }
    }

    MediaPanel {
        id: mediaPanel
        anchorWindow: bar
        anchorItem: mediaTray
        barHeight: bar.height
    }

    NetworkPanel {
        id: networkPanel
        anchorWindow: bar
        anchorItem: networkTray
        barHeight: bar.height
    }

    BluetoothPanel {
        id: bluetoothPanel
        anchorWindow: bar
        anchorItem: bluetoothTray
        barHeight: bar.height
    }

    TrayPanel {
        id: trayPanel
        anchorWindow: bar
        anchorItem: trayIcon
        barHeight: bar.height
    }

    CalendarPanel {
        id: calendarPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    LauncherPanel {
        id: launcherPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    WallpaperPanel {
        id: wallpaperPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    NotificationPanel {
        id: notificationPanel
        anchorWindow: bar
        anchorItem: notificationIcon
        barHeight: bar.height
    }

    OsdPopup {
        id: osdPopup
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    PowerPanel {
        id: powerPanel
        anchorWindow: bar
        anchorItem: battery
        barHeight: bar.height
    }

    NightLightPanel {
        id: nightLightPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    ClipboardPanel {
        id: clipboardPanel
        anchorWindow: bar
        anchorItem: clock
        barHeight: bar.height
    }

    ControlCenterPanel {
        id: controlCenterPanel
        anchorWindow: bar
        anchorItem: null
        barHeight: bar.height

        // Open the requested panel on this same bar, under its tray item.
        onPanelRequested: name => {
            if (name === "network")
                networkPanel.toggle();
            else if (name === "bluetooth")
                bluetoothPanel.toggle();
            else if (name === "power")
                powerPanel.toggle();
            else if (name === "nightlight")
                nightLightPanel.toggle();
            else if (name === "media")
                mediaPanel.toggle();
        }
    }

    // PolicyKit prompt, top-center like the launcher (anchorItem: null).
    // Daemon-driven: shell.qml opens/closes this on the focused bar.
    PolkitPanel {
        id: polkitPanel
        anchorWindow: bar
        anchorItem: null
        barHeight: bar.height
    }

    // Show the OSD on the monitor that owns the focused workspace only, so a
    // volume/brightness change does not light up every bar at once.
    Connections {
        target: Osd
        enabled: bar.hyprMonitor !== null && Hyprland.focusedMonitor !== null && Hyprland.focusedMonitor.name === bar.hyprMonitor.name

        function onShown() {
            osdPopup.open();
        }

        function onHidden() {
            osdPopup.close();
        }
    }

    function toggleWallpaperPanel() {
        wallpaperPanel.toggle();
    }

    function toggleLauncherPanel() {
        launcherPanel.toggle();
    }

    function toggleBluetoothPanel() {
        bluetoothPanel.toggle();
    }

    function toggleNetworkPanel() {
        networkPanel.toggle();
    }

    function toggleTrayPanel() {
        trayPanel.toggle();
    }

    function toggleCalendarPanel() {
        calendarPanel.toggle();
    }

    function toggleNotificationPanel() {
        notificationPanel.toggle();
    }

    function togglePowerPanel() {
        powerPanel.toggle();
    }

    function toggleControlCenterPanel() {
        controlCenterPanel.toggle();
    }

    function toggleNightLightPanel() {
        nightLightPanel.toggle();
    }

    function toggleMediaPanel() {
        mediaPanel.toggle();
    }

    function toggleClipboardPanel() {
        clipboardPanel.toggle();
    }

    function showPolkit() {
        if (!polkitPanel.isOpen)
            polkitPanel.open();
    }

    function hidePolkit() {
        if (polkitPanel.isOpen)
            polkitPanel.close();
    }
}
