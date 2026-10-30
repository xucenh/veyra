import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services

PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    color: "black"
    exclusionMode: ExclusionMode.Ignore
    aboveWindows: false
    focusable: false

    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "quickshell-wallpaper"

    Image {
        anchors.fill: parent
        source: Wallpapers.fileUrl(Wallpapers.current)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        // Exactly one screen of pixels: 1.2x oversampling only added ~12 MB of
        // decoded pixmap for detail no one can see on a 1:1 1080p panel.
        sourceSize.width: Math.max(1, Math.round(root.width))
        sourceSize.height: Math.max(1, Math.round(root.height))

        Behavior on opacity {
            enabled: Settings.animationsEnabled
            NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
        }
    }
}
