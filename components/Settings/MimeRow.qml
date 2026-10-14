import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.services
import qs.components.Networking

// One MIME type row: friendly name + mime/exts, current default app button
// (opens an inline handler picker), a "test" pill that xdg-opens a sample
// file, and a reset button when a user default overrides the system one.
// Fully rounded cards per the design rule; text truncates, never wraps.
Rectangle {
    id: root

    required property int barHeight
    property var entry: null

    property bool pickerOpen: false

    readonly property string eff: entry ? MimeApps.effectiveOf(entry) : ""
    readonly property bool canTest: !!entry && entry.exts.length > 0 && root.eff !== ""
    readonly property bool hasOverride: !!entry && MimeApps.hasUserDefault(entry.mime)

    width: parent ? parent.width : 0
    implicitHeight: col.implicitHeight + 20
    color: Colors.surface_container_low
    radius: 16

    Column {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 10
        spacing: 8

        Row {
            id: mainRow
            width: parent.width
            spacing: 8

            Column {
                id: infoCol
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - defaultBtn.width - parent.spacing
                    - (testBtn.visible ? testBtn.width + parent.spacing : 0)
                    - (resetBtn.visible ? resetBtn.width + parent.spacing : 0)

                Text {
                    width: parent.width
                    text: root.entry ? root.entry.desc : ""
                    color: Colors.on_surface
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.38 * Settings.fontScale)
                    font.bold: true
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    width: parent.width
                    text: root.entry ? (root.entry.mime + (root.entry.exts.length > 0 ? "  ·  " + root.entry.exts.map(e => "." + e).join(" ") : "")) : ""
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            Rectangle {
                id: defaultBtn
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(appLabel.implicitWidth + appIcon.width + 30, 210)
                height: Math.round(root.barHeight * 0.82)
                radius: height / 2
                color: btnHover.containsMouse ? Colors.surface_container_highest : Colors.surface_container_high
                enabled: !!root.entry && root.entry.handlers.length > 0

                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation { duration: 140; easing.type: Easing.InOutQuad }
                }

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 12
                    spacing: 8

                    IconImage {
                        id: appIcon
                        anchors.verticalCenter: parent.verticalCenter
                        implicitSize: Math.round(root.barHeight * 0.44)
                        source: MimeApps.appIcon(root.eff)
                        visible: source !== ""
                    }

                    Text {
                        id: appLabel
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x
                        text: root.eff !== "" ? MimeApps.appName(root.eff) : (root.entry && root.entry.handlers.length > 0 ? "none" : "no app")
                        color: Colors.on_surface
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                }

                MouseArea {
                    id: btnHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: parent.enabled
                    onClicked: root.pickerOpen = !root.pickerOpen
                }
            }

            Rectangle {
                id: testBtn
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(testLabel.implicitWidth + 24, Math.round(root.barHeight * 1.5))
                height: Math.round(root.barHeight * 0.82)
                radius: height / 2
                visible: root.canTest
                color: testHover.containsMouse ? Qt.lighter(Colors.primary, 1.18) : Colors.primary

                Behavior on color {
                    enabled: Settings.animationsEnabled
                    ColorAnimation { duration: 140; easing.type: Easing.InOutQuad }
                }

                Text {
                    id: testLabel
                    anchors.centerIn: parent
                    text: "test"
                    color: Colors.on_primary
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                    font.bold: true
                }

                MouseArea {
                    id: testHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.entry)
                            MimeApps.testOpen(root.entry.mime);
                    }
                }
            }

            IconButton {
                id: resetBtn
                anchors.verticalCenter: parent.verticalCenter
                visible: root.hasOverride
                barHeight: root.barHeight
                glyph: "\u{f01b4}"
                tint: Colors.on_surface_variant
                onActivated: {
                    if (root.entry)
                        MimeApps.resetDefault(root.entry.mime);
                }
            }
        }

        Column {
            width: parent.width
            spacing: 4
            visible: root.pickerOpen && !!root.entry && root.entry.handlers.length > 0

            Repeater {
                model: root.entry ? root.entry.handlers : []

                Rectangle {
                    required property string modelData
                    readonly property bool isCurrent: root.eff === modelData

                    width: parent.width
                    height: Math.round(root.barHeight * 0.86)
                    radius: height / 2
                    color: isCurrent ? Colors.primary : (pickHover.containsMouse ? Colors.surface_container_high : "transparent")

                    Behavior on color {
                        enabled: Settings.animationsEnabled
                        ColorAnimation { duration: 140; easing.type: Easing.InOutQuad }
                    }

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        IconImage {
                            anchors.verticalCenter: parent.verticalCenter
                            implicitSize: Math.round(root.barHeight * 0.44)
                            source: MimeApps.appIcon(parent.parent.modelData)
                            visible: source !== ""
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - x - (stateTag.visible ? stateTag.width + 8 : 0)
                            text: MimeApps.appName(parent.parent.modelData)
                            color: parent.parent.isCurrent ? Colors.on_primary : Colors.on_surface
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(root.barHeight * 0.34 * Settings.fontScale)
                            font.bold: parent.parent.isCurrent
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }

                        Text {
                            id: stateTag
                            anchors.verticalCenter: parent.verticalCenter
                            visible: parent.parent.isCurrent
                            text: "default"
                            color: Colors.on_primary
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(root.barHeight * 0.3 * Settings.fontScale)
                        }
                    }

                    MouseArea {
                        id: pickHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.entry) {
                                MimeApps.setDefault(root.entry.mime, parent.modelData);
                                root.pickerOpen = false;
                            }
                        }
                    }
                }
            }
        }
    }
}
