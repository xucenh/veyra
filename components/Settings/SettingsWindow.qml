import QtQuick
import Quickshell
import qs.services
import qs.components.Networking

// Settings app: a normal OS window (FloatingWindow, managed by Hyprland like
// any other application), NOT a layer-shell popup. Visibility is owned by
// `Settings.visible` (`qs ipc call settings toggle`); closing the window
// hides it instead of destroying state.
FloatingWindow {
    id: root

    title: "Settings"
    minimumSize: Qt.size(520, 420)
    implicitWidth: 600
    implicitHeight: 720
    visible: Settings.visible
    color: Colors.background

    onClosed: Settings.hide()

    Item {
        id: focusHolder
        anchors.fill: parent
        focus: Settings.visible

        Keys.onEscapePressed: Settings.hide()

        Column {
            id: layout
            anchors.fill: parent
            anchors.margins: 20
            spacing: 14

            Row {
                id: headerRow
                width: parent.width
                spacing: 10

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - closeBtn.width - 10
                    text: "settings"
                    color: Colors.on_surface
                    font.family: Fonts.regular
                    font.pixelSize: Math.round(Settings.barHeight * 0.55 * Settings.fontScale)
                    font.bold: true
                    elide: Text.ElideRight
                }

                IconButton {
                    id: closeBtn
                    anchors.verticalCenter: parent.verticalCenter
                    barHeight: Settings.barHeight
                    glyph: "\u{f0156}"
                    onActivated: Settings.hide()
                }
            }

            Flickable {
                width: parent.width
                height: parent.height - headerRow.height - layout.spacing
                contentWidth: width
                contentHeight: sections.implicitHeight
                clip: true
                flickableDirection: Flickable.VerticalFlick

                Column {
                    id: sections
                    width: parent.width
                    spacing: 14

                    SettingsSection {
                        width: parent.width
                        title: "bar"

                        SliderRow {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "bar height"
                            valueText: Settings.barHeight + " px"
                            from: Settings.barMin
                            to: Settings.barMax
                            stepSize: 1
                            value: Settings.barHeight
                            onMoved: (v) => Settings.setBarHeight(v)
                        }

                        CheckRow {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "floating bar"
                            checked: Settings.barFloating
                            onToggled: Settings.setBarFloating(!Settings.barFloating)
                        }

                        SliderRow {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "floating side inset"
                            valueText: Settings.barSideMargin + " px"
                            from: Settings.barMarginMin
                            to: Settings.barMarginMax
                            stepSize: 1
                            value: Settings.barSideMargin
                            enabled: Settings.barFloating
                            onMoved: (v) => Settings.setBarSideMargin(v)
                        }

                        Text {
                            width: parent.width
                            text: "off = bar spans the full width, stuck to the top edge"
                            color: Colors.on_surface_variant
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                            wrapMode: Text.WordWrap
                        }
                    }

                    SettingsSection {
                        width: parent.width
                        title: "text"

                        SliderRow {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "font size"
                            valueText: Math.round(Settings.fontScale * 100) + "%"
                            from: Settings.scaleMin
                            to: Settings.scaleMax
                            stepSize: 0.05
                            value: Settings.fontScale
                            onMoved: (v) => Settings.setFontScale(v)
                        }

                        FieldLabel {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "interface font"
                            placeholder: "Iosevka"
                            value: Settings.fontRegular
                            onEdited: (v) => Settings.setFontRegular(v)
                        }

                        FieldLabel {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "fixed-width font"
                            placeholder: "Iosevka Fixed"
                            value: Settings.fontFixed
                            onEdited: (v) => Settings.setFontFixed(v)
                        }

                        FieldLabel {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "icon font"
                            placeholder: "IosevkaTerm Nerd Font"
                            value: Settings.fontIcons
                            onEdited: (v) => Settings.setFontIcons(v)
                        }
                    }

                    SettingsSection {
                        width: parent.width
                        title: "icons"

                        SliderRow {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "icon size"
                            valueText: Math.round(Settings.iconScale * 100) + "%"
                            from: Settings.scaleMin
                            to: Settings.scaleMax
                            stepSize: 0.05
                            value: Settings.iconScale
                            onMoved: (v) => Settings.setIconScale(v)
                        }
                    }

                    SettingsSection {
                        width: parent.width
                        title: "animations"

                        CheckRow {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "enable animations"
                            checked: Settings.animationsEnabled
                            onToggled: Settings.setAnimationsEnabled(!Settings.animationsEnabled)
                        }

                        Text {
                            width: parent.width
                            text: "off = every fade, slide and transition applies instantly"
                            color: Colors.on_surface_variant
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                            wrapMode: Text.WordWrap
                        }
                    }

                    SettingsSection {
                        width: parent.width
                        title: "effects"

                        CheckRow {
                            width: parent.width
                            barHeight: Settings.barHeight
                            label: "enable shadows"
                            checked: Settings.shadowsEnabled
                            onToggled: Settings.setShadowsEnabled(!Settings.shadowsEnabled)
                        }

                        Text {
                            width: parent.width
                            text: "off = flat bar and popups, no drop shadows"
                            color: Colors.on_surface_variant
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                            wrapMode: Text.WordWrap
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: 10

                        ActionButton {
                            width: (parent.width - 10) / 2
                            barHeight: Settings.barHeight
                            label: "reset defaults"
                            onActivated: Settings.resetDefaults()
                        }

                        ActionButton {
                            width: (parent.width - 10) / 2
                            barHeight: Settings.barHeight
                            label: "close"
                            accent: true
                            onActivated: Settings.hide()
                        }
                    }

                    Text {
                        width: parent.width
                        text: "changes apply instantly and persist across reloads"
                        color: Colors.on_surface_variant
                        font.family: Fonts.regular
                        font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
