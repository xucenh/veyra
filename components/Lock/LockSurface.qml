import QtQuick
import Quickshell
import Quickshell.Wayland
import QtQuick.Effects
import qs.services
import qs.components.Networking

// One per screen while `Lock.locked`. Opaque (transparent lock surfaces are
// ignored by most compositors). Background = frozen live-desktop frame,
// blurred; falls back to the blurred wallpaper when screencopy has no content.
WlSessionLockSurface {
    id: surface

    color: Colors.background

    ScreencopyView {
        id: shot
        anchors.fill: parent
        captureSource: surface.screen
        live: false

        Component.onCompleted: shot.captureFrame()
    }

    Image {
        id: wallFallback
        anchors.fill: parent
        visible: !shot.hasContent
        source: Wallpapers.fileUrl(Wallpapers.current)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        // A 4K wallpaper would otherwise decode to 33 MB for a 1080p screen.
        sourceSize.width: Math.max(1, Math.round(width))
        sourceSize.height: Math.max(1, Math.round(height))
    }

    // Two chained passes: blurMax 64 is the MultiEffect ceiling, and gaussian
    // radii add in quadrature, so two full passes blur ~90px effective (~40%
    // stronger than one). Screen content must stay unrecognizable when locked.
    // Grade + first blur at full resolution, then the same 64px blur on a
    // quarter-size copy (each pixel there covers 4 screen pixels → ~256px
    // effective, ~2x the old triple-pass strength), then upscale to screen.
    // Cheap (tiny texture) and screen content stays unrecognizable.
    MultiEffect {
        id: blurPass1
        anchors.fill: parent
        source: shot.hasContent ? shot : wallFallback
        blurEnabled: true
        blur: 1.0
        blurMax: 64
        brightness: -0.2
        contrast: -0.3
        autoPaddingEnabled: false
    }

    MultiEffect {
        id: smallBlur
        width: Math.max(1, Math.round(parent.width / 4))
        height: Math.max(1, Math.round(parent.height / 4))
        source: blurPass1
        blurEnabled: true
        blur: 1.0
        blurMax: 64
        autoPaddingEnabled: false
    }

    MultiEffect {
        anchors.fill: parent
        source: smallBlur
        autoPaddingEnabled: false
    }

    // Click anywhere to focus the password box.
    MouseArea {
        anchors.fill: parent
        onClicked: field.focusInput()
    }

    Item {
        id: card
        anchors.centerIn: parent
        width: 340
        height: layout.implicitHeight

        transform: Translate {
            id: cardShift
        }

        SequentialAnimation {
            id: shake
            NumberAnimation { target: cardShift; property: "x"; to: -14; duration: 60 }
            NumberAnimation { target: cardShift; property: "x"; to: 12; duration: 60 }
            NumberAnimation { target: cardShift; property: "x"; to: -8; duration: 60 }
            NumberAnimation { target: cardShift; property: "x"; to: 6; duration: 60 }
            NumberAnimation { target: cardShift; property: "x"; to: 0; duration: 60 }
        }

        Connections {
            target: Lock
            function onFailCountChanged() {
                field.clear();
                if (Settings.animationsEnabled)
                    shake.start();
            }
        }

        Column {
            id: layout
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 10

            SystemClock {
                id: clock
                precision: SystemClock.Minutes
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Qt.formatDateTime(clock.date, "HH:mm")
                color: Colors.on_background
                font.family: Fonts.fixed
                font.pixelSize: Math.round(76 * Settings.fontScale)
                font.bold: true
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Qt.formatDateTime(clock.date, "dddd, MMMM d")
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(17 * Settings.fontScale)
            }

            Item { width: 1; height: 10 }

            PasswordField {
                id: field
                barHeight: 40
                width: parent.width
                placeholder: "Password"
                active: true
                onAccepted: Lock.submit(field.text)
                onKeyPressed: event => {
                    if (event.key === Qt.Key_Escape)
                        field.clear();
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: Lock.errorLine !== ""
                text: Lock.errorLine
                color: Colors.error
                font.family: Fonts.regular
                font.pixelSize: Math.round(14 * Settings.fontScale)
            }

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: kbText.implicitWidth + 28
                height: 30
                radius: Radii.pill(height)
                color: Settings.innerSurface(Colors.surface_container_high)

                Text {
                    id: kbText
                    anchors.centerIn: parent
             text: Lock.kbLayout
                    color: Colors.on_surface_variant
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(13 * Settings.fontScale)
                    font.bold: true
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "press Enter to unlock"
                color: Colors.on_surface_variant
                font.family: Fonts.regular
                font.pixelSize: Math.round(12 * Settings.fontScale)
            }
        }
    }

    // Focus sink: `Lock.preUnlock()` fires on PAM success while this surface
    // is still mapped, so parking focus here (plain Item, never
    // IM-accepting → no re-enable) makes Qt disable the text-input-v3 surface
    // before quickshell tears the lock surfaces down — see the "Wayland
    // text-input focus" section in AGENTS.md.
    Item {
        id: inputSink
    }

    Connections {
        target: Lock
        function onPreUnlock() {
            inputSink.forceActiveFocus();
        }
    }

    // Layer surface must be mapped before focus lands (same as launcher).
    Component.onCompleted: Qt.callLater(field.focusInput)
}
