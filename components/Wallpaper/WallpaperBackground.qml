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
        sourceSize.width: Math.round(root.width * 1.2)
        sourceSize.height: Math.round(root.height * 1.2)

        Behavior on opacity {
            enabled: Settings.animationsEnabled
            NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
        }
    }
}
