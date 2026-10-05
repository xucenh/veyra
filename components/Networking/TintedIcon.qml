import QtQuick
import QtQuick.Effects
import QtQuick.Window

// Sharp-tinted SVG icon (ALL svg icons go through here).
// tints in-shader via MultiEffect (no offscreen resample like ColorOverlay).
Item {
    id: root

    required property string path
    required property color tint
    property alias smooth: img.smooth

    implicitWidth: 24
    implicitHeight: 24

    Image {
        id: img
        anchors.fill: parent
        source: root.path === "" ? "" : "file://" + root.path
        sourceSize.width: Math.max(1, Math.round(width * Screen.devicePixelRatio))
        sourceSize.height: Math.max(1, Math.round(height * Screen.devicePixelRatio))
        fillMode: Image.PreserveAspectFit
        smooth: true
        visible: false
    }

    MultiEffect {
        anchors.fill: parent
        source: img
        brightness: 1.0
        colorization: 1.0
        colorizationColor: root.tint
    }
}
