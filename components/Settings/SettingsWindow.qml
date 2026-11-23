import QtQuick
import Quickshell
import qs.services
import qs.components.Networking
import qs.components.Popups

// Settings app: a normal OS window (FloatingWindow, managed by the compositor
// like any other application), NOT a layer-shell popup. Visibility is owned by
// `Settings.visible` (`qs ipc call settings toggle`). shell.qml creates this
// window through a `LazyLoader` on `Settings.visible`, so hiding it DESTROYS
// the window (fresh wl_surface per open — see the Qt 6.12 note in AGENTS.md);
// per-window UI state like the selected tab therefore resets on each open.
//
// Five vertical tabs share the window: `general` (shell-wide toggles, currently
// just a placeholder dynamic island switch), `appearance` (bar/text/icons/effects
// sections), `profiles` (per-power-mode appearance profiles, owned by
// components/Settings/ProfileEditor.qml), `bar` (which widgets live in which bar
// zone, drag & drop, owned by components/Settings/BarEditor.qml) and `mime`
// (system MIME database + default apps, owned by services/MimeApps.qml). The rail
// is fully rounded pills per the design rule.
FloatingWindow {
    id: root

    property string tab: "appearance"

    title: "Settings"
    minimumSize: Qt.size(640, 520)
    implicitWidth: 760
    implicitHeight: 720
    visible: Settings.visible
    color: Colors.background

    // WM close: quickshell emits `closed` from the backing window's hide —
    // which runs BEFORE the platform surface is destroyed (QWindow flips
    // visibility first, tears the platform window down only after) — so
    // hide() still gets its `hiding` blur in while the wl_surface is alive
    // (see the sink note below). `closing` is not exposed by quickshell's
    // FloatingWindow (proxy type).
    onClosed: Settings.hide()
    onVisibleChanged: {
        if (!visible)
            MimeApps.closeCombo();
    }

    function showMime() {
        MimeApps.open();
    }

    onTabChanged: {
        MimeApps.closeCombo();
        if (root.tab === "mime")
            root.showMime();
        else
            MimeApps.release();
        if (root.tab === "profiles")
            Profiles.ensureLoaded();
    }

    // Wayland text-input-v3 bookkeeping: Qt only releases a window's
    // text-input surface on a focus-object change made while that surface is
    // still alive (see PopupBase.close()). `Settings.hide()` emits `hiding`
    // BEFORE `visible` flips, so parking focus on this plain item (never
    // IM-accepting → setFocusObject() skips the re-enable) makes Qt disable
    // the surface right there. Covers Esc, IPC/toggle (hide()) and the WM
    // close (onClosed → hide()). A combo popup must go too: shell.qml destroys
    // this window right after `hiding`, and an open dropdown would be torn
    // down mid-grab.
    Connections {
        target: Settings
        function onHiding() {
            inputSink.forceActiveFocus();
            MimeApps.closeCombo();
        }
    }

    Item {
        id: inputSink
    }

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

            Row {
                id: body
                width: parent.width
                height: parent.height - headerRow.height - layout.spacing
                spacing: 12

                Column {
                    id: rail
                    width: 150
                    height: parent.height
                    spacing: 8

                    Repeater {
                        model: [
                            { key: "general", label: "general" },
                            { key: "appearance", label: "appearance" },
                            { key: "profiles", label: "profiles" },
                            { key: "bar", label: "bar widgets" },
                            { key: "mime", label: "default apps" }
                        ]

                        Rectangle {
                            required property var modelData
                            readonly property bool selected: root.tab === modelData.key

                            width: rail.width
                            height: Math.round(Settings.barHeight * 1.0)
                            radius: Radii.pill(height)
                            color: selected ? Colors.primary
                                : (tabHover.containsMouse ? Settings.innerSurface(Colors.surface_container_high) : "transparent")

                            Behavior on color {
                                enabled: Settings.animationsEnabled
                                ColorAnimation { duration: 150 }
                            }

                            Text {
                                anchors.centerIn: parent
                                width: parent.width - 28
                                horizontalAlignment: Text.AlignHCenter
                                text: parent.modelData.label
                                color: parent.selected ? Colors.on_primary : Colors.on_surface
                                font.family: Fonts.regular
                                font.pixelSize: Math.round(Settings.barHeight * 0.36 * Settings.fontScale)
                                font.bold: parent.selected
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }

                            MouseArea {
                                id: tabHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.tab = parent.modelData.key
                            }
                        }
                    }
                }

                Item {
                    id: content
                    width: parent.width - rail.width - body.spacing
                    height: parent.height

                    Flickable {
                        anchors.fill: parent
                        visible: root.tab === "general"
                        contentWidth: width
                        contentHeight: generalSections.implicitHeight
                        clip: true
                        flickableDirection: Flickable.VerticalFlick

                        Column {
                            id: generalSections
                            width: parent.width
                            spacing: 14

                            SettingsSection {
                                width: parent.width
                                title: "shell"

                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "dynamic island mode"
                                    checked: Settings.dynamicIslandMode
                                    onToggled: Settings.setDynamicIslandMode(!Settings.dynamicIslandMode)
                                }

                                Text {
                                    width: parent.width
                                    text: "shrinks the bar to a small pill at the top center and empties it: the launcher (and future island panels) expand out of it, over windows"
                                    color: Colors.on_surface_variant
                                    font.family: Fonts.regular
                                    font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                                    wrapMode: Text.WordWrap
                                }
                            }
                        }
                    }

                    Flickable {
                        anchors.fill: parent
                        visible: root.tab === "appearance"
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
                                    label: "side inset"
                                    valueText: Settings.barSideMargin + " px"
                                    from: Settings.barMarginMin
                                    to: Settings.barMarginMax
                                    stepSize: 1
                                    value: Settings.barSideMargin
                                    onMoved: (v) => Settings.setBarSideMargin(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "top gap"
                                    valueText: Settings.barTopGap + " px"
                                    from: Settings.barTopGapMin
                                    to: Settings.barTopGapMax
                                    stepSize: 1
                                    value: Settings.barTopGap
                                    // Only has an effect while floating or in
                                    // island mode; sticky is flush to the edge.
                                    enabled: Settings.barFloating || Settings.dynamicIslandMode
                                    onMoved: (v) => Settings.setBarTopGap(v)
                                }

                                Text {
                                    width: parent.width
                                    text: "left/right inset applies in both states; top gap applies while floating or in island mode, a sticky bar stays flush to the top edge"
                                    color: Colors.on_surface_variant
                                    font.family: Fonts.regular
                                    font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                                    wrapMode: Text.WordWrap
                                }
                            }

                            SettingsSection {
                                width: parent.width
                                title: "shape"

                                // ONE rounding control for shell AND niri: the
                                // checkbox is the on/off, the slider the amount.
                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "rounded corners"
                                    checked: Settings.cornersEnabled
                                    onToggled: {
                                        Settings.cornersEnabled = !Settings.cornersEnabled;
                                        Settings.schedulePersist();
                                    }
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "corner roundness"
                                    // Same knob drives the window corners of
                                    // BOTH compositors (services/NiriLook.qml,
                                    // services/HyprLook.qml) — shown here so
                                    // they can never disagree.
                                    valueText: Math.round(Settings.roundness * 100) + "% · windows "
                                        + Settings.windowCorner + "px"
                                    from: Settings.roundnessMin
                                    to: Settings.roundnessMax
                                    stepSize: 0.05
                                    value: Settings.roundness
                                    enabled: Settings.cornersEnabled
                                    onMoved: (v) => Settings.setRoundness(v)
                                }

                                Text {
                                    width: parent.width
                                    text: "0% = sharp corners everywhere, 100% = fully round pills, 32 px panels and 18 px windows"
                                    color: Colors.on_surface_variant
                                    font.family: Fonts.regular
                                    font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                                    wrapMode: Text.WordWrap
                                }

                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "borders"
                                    checked: Settings.bordersEnabled
                                    onToggled: {
                                        Settings.bordersEnabled = !Settings.bordersEnabled;
                                        Settings.schedulePersist();
                                    }
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    // ONE width: bar pill, every panel and
                                    // the niri window border.
                                    label: "border width"
                                    valueText: Settings.border === 0
                                        ? "off" : Settings.border + " px"
                                    from: Settings.borderMin
                                    to: Settings.borderMax
                                    stepSize: 1
                                    value: Settings.borderWidth
                                    enabled: Settings.bordersEnabled
                                    onMoved: (v) => Settings.setBorderWidth(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    // The bar pill only; panels + niri windows
                                    // keep the width above.
                                    label: "bar border width"
                                    valueText: Settings.barBorder === 0
                                        ? "off" : Settings.barBorder + " px"
                                    from: Settings.borderMin
                                    to: Settings.borderMax
                                    stepSize: 1
                                    value: Settings.barBorderWidth
                                    enabled: Settings.bordersEnabled
                                    onMoved: (v) => Settings.setBarBorderWidth(v)
                                }

                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "border opacity"
                                    checked: Settings.borderOpacity
                                    onToggled: {
                                        Settings.borderOpacity = !Settings.borderOpacity;
                                        Settings.schedulePersist();
                                    }
                                }
                            }

                            SettingsSection {
                                width: parent.width
                                title: "compositor"

                                // Quickshell owns these two toggles on BOTH
                                // compositors: niri gets a file rewrite
                                // (services/NiriLook.qml), Hyprland gets the
                                // same values pushed with hyprctl
                                // (services/HyprLook.qml).
                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "window gaps"
                                    checked: Settings.niriGaps
                                    onToggled: {
                                        Settings.niriGaps = !Settings.niriGaps;
                                        Settings.schedulePersist();
                                    }
                                }

                                Text {
                                    width: parent.width
                                    text: "one switch per concept for whichever compositor is running: niri rewrites ~/.config/niri/<name>/active.kdl and reloads by itself, Hyprland gets the same value from hyprctl. shadow, animations and blur follow the effects section, corners and border follow the shape section — the shared switches have no compositor-only twins; tuning rows only one side has hide while you are in it. focus ring and tab indicator are not managed: edit their active.kdl by hand if you need them"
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
                                    // NOT forced off in power-saver: a saver
                                    // profile may keep animations on.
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
                                    enabled: !PowerMode.saver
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

                                // Shadow tuning. softness/spread/offset are one
                                // value for niri, Hyprland and the shell where
                                // they exist; Hyprland-only and niri-only rows
                                // stay hidden on the other session.
                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "shadow softness"
                                    valueText: Settings.shadowSoftness + " px"
                                    from: Settings.shadowSoftnessMin
                                    to: Settings.shadowSoftnessMax
                                    stepSize: 1
                                    value: Settings.shadowSoftness
                                    enabled: Settings.shadowsEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setShadowSoftness(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "shadow spread"
                                    valueText: Settings.shadowSpread + " px"
                                    from: Settings.shadowSpreadMin
                                    to: Settings.shadowSpreadMax
                                    stepSize: 1
                                    value: Settings.shadowSpread
                                    enabled: Settings.shadowsEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setShadowSpread(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "shadow offset x"
                                    valueText: Settings.shadowOffsetX + " px"
                                    from: Settings.shadowOffsetMin
                                    to: Settings.shadowOffsetMax
                                    stepSize: 1
                                    value: Settings.shadowOffsetX
                                    enabled: Settings.shadowsEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setShadowOffsetX(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "shadow offset y"
                                    valueText: Settings.shadowOffsetY + " px"
                                    from: Settings.shadowOffsetMin
                                    to: Settings.shadowOffsetMax
                                    stepSize: 1
                                    value: Settings.shadowOffsetY
                                    enabled: Settings.shadowsEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setShadowOffsetY(v)
                                }

                                // Hyprland-only: falloff curve, scale and sharp.
                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    visible: !Session.isNiri
                                    label: "shadow falloff power"
                                    valueText: Settings.hyprShadowRenderPower + ""
                                    from: Settings.hyprShadowRenderPowerMin
                                    to: Settings.hyprShadowRenderPowerMax
                                    stepSize: 1
                                    value: Settings.hyprShadowRenderPower
                                    enabled: Settings.shadowsEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setHyprShadowRenderPower(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    visible: !Session.isNiri
                                    label: "shadow scale"
                                    valueText: Settings.hyprShadowScale.toFixed(2) + "×"
                                    from: Settings.hyprShadowScaleMin
                                    to: Settings.hyprShadowScaleMax
                                    stepSize: 0.05
                                    value: Settings.hyprShadowScale
                                    enabled: Settings.shadowsEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setHyprShadowScale(v)
                                }

                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    visible: !Session.isNiri
                                    label: "sharp shadow edges"
                                    checked: Settings.hyprShadowSharp
                                    enabled: Settings.shadowsEnabled && !PowerMode.saver
                                    onToggled: Settings.setHyprShadowSharp(!Settings.hyprShadowSharp)
                                }

                                // niri-only: draw the shadow behind the window
                                // instead of only around it.
                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    visible: Session.isNiri
                                    label: "shadow behind window"
                                    checked: Settings.niriShadowBehindWindow
                                    enabled: Settings.shadowsEnabled && !PowerMode.saver
                                    onToggled: Settings.setNiriShadowBehindWindow(!Settings.niriShadowBehindWindow)
                                }

                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "transparency"
                                    checked: Settings.transparencyEnabled
                                    // Power-saver forces it off (Profiles.qml).
                                    enabled: !PowerMode.saver
                                    onToggled: Settings.setTransparencyEnabled(!Settings.transparencyEnabled)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "transparency level"
                                    valueText: Math.round(Settings.transparency * 100) + "%"
                                    from: Settings.transparencyMin
                                    to: Settings.transparencyMax
                                    stepSize: 0.05
                                    value: Settings.transparency
                                    enabled: Settings.transparencyEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setTransparency(v)
                                }

                                Text {
                                    width: parent.width
                                    text: "bar and panels: 0% = opaque, higher = more of the desktop shows through"
                                    color: Colors.on_surface_variant
                                    font.family: Fonts.regular
                                    font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                                    wrapMode: Text.WordWrap
                                }

                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "transparent inner surfaces"
                                    checked: Settings.transparencyInner
                                    enabled: Settings.transparencyEnabled && !PowerMode.saver
                                    onToggled: Settings.setTransparencyInner(!Settings.transparencyInner)
                                }

                                Text {
                                    width: parent.width
                                    text: "input fields, list rows, content panels, buttons and hover surfaces use the same level; accent-colored selections stay solid"
                                    color: Colors.on_surface_variant
                                    font.family: Fonts.regular
                                    font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                                    wrapMode: Text.WordWrap
                                }

                                // ONE blur switch for the whole desktop: shell
                                // surfaces request ext-background-effect blur and
                                // the compositor's window blur (niri/Hyprland)
                                // reads the same flag.
                                CheckRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "background blur"
                                    checked: Settings.blurEnabled
                                    enabled: !PowerMode.saver
                                    onToggled: Settings.setBlurEnabled(!Settings.blurEnabled)
                                }

                                Text {
                                    width: parent.width
                                    text: "regular (non-xray) blur behind the bar and panels — it shows what is actually behind them — and composite blur behind windows. surfaces need transparency above 0% for the shell blur to be visible"
                                    color: Colors.on_surface_variant
                                    font.family: Fonts.regular
                                    font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                                    wrapMode: Text.WordWrap
                                }

                                // Blur tuning. Shared options exist once and
                                // drive both compositors; options only one side
                                // has stay hidden on the other session.
                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "blur passes"
                                    valueText: Settings.blurPasses + ""
                                    from: Settings.blurPassesMin
                                    to: Settings.blurPassesMax
                                    stepSize: 1
                                    value: Settings.blurPasses
                                    enabled: Settings.blurEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setBlurPasses(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "blur noise"
                                    valueText: Settings.blurNoise.toFixed(3)
                                    from: Settings.blurNoiseMin
                                    to: Settings.blurNoiseMax
                                    stepSize: 0.005
                                    value: Settings.blurNoise
                                    enabled: Settings.blurEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setBlurNoise(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    label: "blur saturation"
                                    valueText: Math.round(Settings.blurSaturation * 100) + "%"
                                    from: Settings.blurSaturationMin
                                    to: Settings.blurSaturationMax
                                    stepSize: 0.05
                                    value: Settings.blurSaturation
                                    enabled: Settings.blurEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setBlurSaturation(v)
                                }

                                // niri-only: the pixel offset multiplier of
                                // each blur pass.
                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    visible: Session.isNiri
                                    label: "blur offset"
                                    valueText: Settings.niriBlurOffset.toFixed(1)
                                    from: Settings.niriBlurOffsetMin
                                    to: Settings.niriBlurOffsetMax
                                    stepSize: 0.1
                                    value: Settings.niriBlurOffset
                                    enabled: Settings.blurEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setNiriBlurOffset(v)
                                }

                                // Hyprland-only: blur radius and colour
                                // modulation. Vibrancy is the shared
                                // `blur saturation` above.
                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    visible: !Session.isNiri
                                    label: "blur size"
                                    valueText: Settings.hyprBlurSize + " px"
                                    from: Settings.hyprBlurSizeMin
                                    to: Settings.hyprBlurSizeMax
                                    stepSize: 1
                                    value: Settings.hyprBlurSize
                                    enabled: Settings.blurEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setHyprBlurSize(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    visible: !Session.isNiri
                                    label: "blur contrast"
                                    valueText: Settings.hyprBlurContrast.toFixed(2)
                                    from: Settings.hyprBlurContrastMin
                                    to: Settings.hyprBlurContrastMax
                                    stepSize: 0.05
                                    value: Settings.hyprBlurContrast
                                    enabled: Settings.blurEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setHyprBlurContrast(v)
                                }

                                SliderRow {
                                    width: parent.width
                                    barHeight: Settings.barHeight
                                    visible: !Session.isNiri
                                    label: "blur brightness"
                                    valueText: Settings.hyprBlurBrightness.toFixed(2)
                                    from: Settings.hyprBlurBrightnessMin
                                    to: Settings.hyprBlurBrightnessMax
                                    stepSize: 0.05
                                    value: Settings.hyprBlurBrightness
                                    enabled: Settings.blurEnabled && !PowerMode.saver
                                    onMoved: (v) => Settings.setHyprBlurBrightness(v)
                                }
                            }

                            Row {
                                width: parent.width
                                spacing: 10

                                ActionButton {
                                    width: (parent.width - 10) / 2
                                    barHeight: Settings.barHeight
                                    label: "reset defaults"
                                    onActivated: {
                                        Settings.resetDefaults();
                                        // Reset re-enables the effects; in power-saver
                                        // the mode invariant still wins.
                                        if (PowerMode.saver)
                                            Profiles.applySaverLock();
                                    }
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

                    Flickable {
                        anchors.fill: parent
                        visible: root.tab === "bar"
                        contentWidth: width
                        contentHeight: barEditor.implicitHeight
                        clip: true
                        flickableDirection: Flickable.VerticalFlick

                        BarEditor {
                            id: barEditor
                            width: parent.width
                            onMoveRequested: (kind, zone, index) => Settings.barMove(kind, zone, index)
                        }
                    }

                    Flickable {
                        anchors.fill: parent
                        visible: root.tab === "profiles"
                        contentWidth: width
                        contentHeight: profileEditor.implicitHeight
                        clip: true
                        flickableDirection: Flickable.VerticalFlick

                        ProfileEditor {
                            id: profileEditor
                            width: parent.width
                            barHeight: Settings.barHeight
                        }
                    }

                    Item {
                        anchors.fill: parent
                        visible: root.tab === "mime"

                        SearchField {
                            id: mimeSearch
                            active: Settings.visible && root.tab === "mime"
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            barHeight: Settings.barHeight
                            activePlaceholder: "search types, extensions, mime…"
                            countText: MimeApps.ready ? (MimeApps.rows.length + " / " + MimeApps.total) : (MimeApps.error !== "" ? MimeApps.error : "indexing…")
                            onEdited: (q) => MimeApps.setQuery(q)
                        }

                        Flow {
                            id: chipFlow
                            anchors.top: mimeSearch.bottom
                            anchors.topMargin: 10
                            anchors.left: parent.left
                            anchors.right: parent.right
                            spacing: 8

                            Repeater {
                                model: MimeApps.groups

                                Rectangle {
                                    required property string modelData
                                    readonly property bool selected: MimeApps.groupFilter === modelData

                                    width: chipText.implicitWidth + 26
                                    height: 30
                                    radius: Radii.fixed(15)
                                    color: selected ? Colors.primary
                                        : (chipHover.containsMouse
                                            ? Settings.innerSurface(Colors.surface_container_high)
                                            : Settings.innerSurface(Colors.surface_container_low))

                                    Behavior on color {
                                        enabled: Settings.animationsEnabled
                                        ColorAnimation { duration: 140; easing.type: Easing.InOutQuad }
                                    }

                                    Text {
                                        id: chipText
                                        anchors.centerIn: parent
                                        text: parent.modelData
                                        color: parent.selected ? Colors.on_primary : Colors.on_surface
                                        font.family: Fonts.regular
                                        font.pixelSize: Math.round(Settings.barHeight * 0.32 * Settings.fontScale)
                                        font.bold: parent.selected
                                    }

                                    MouseArea {
                                        id: chipHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: MimeApps.setGroup(parent.modelData)
                                    }
                                }
                            }
                        }

                        ListView {
                            id: mimeList
                            anchors.top: chipFlow.bottom
                            anchors.topMargin: 10
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: mimeFooter.top
                            anchors.bottomMargin: 8
                            clip: true
                            spacing: 8
                            boundsBehavior: Flickable.StopAtBounds
                            // Locked while a row combo is out: the dropdown
                            // owns the wheel then, the page must not move.
                            interactive: MimeApps.openCombo === ""
                            model: MimeApps.rows

                            delegate: MimeRow {
                                required property var modelData

                                barHeight: Settings.barHeight
                                entry: modelData
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: MimeApps.ready && MimeApps.rows.length === 0
                                text: "no types match this search"
                                color: Colors.on_surface_variant
                                font.family: Fonts.regular
                                font.pixelSize: Math.round(Settings.barHeight * 0.36 * Settings.fontScale)
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: !MimeApps.ready
                                text: MimeApps.error !== "" ? MimeApps.error : "indexing mime database…"
                                color: Colors.on_surface_variant
                                font.family: Fonts.regular
                                font.pixelSize: Math.round(Settings.barHeight * 0.36 * Settings.fontScale)
                            }
                        }

                        Text {
                            id: mimeFooter
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            anchors.right: parent.right
                            text: "defaults live in ~/.config/mimeapps.list · trash = back to system default"
                            color: Colors.on_surface_variant
                            font.family: Fonts.regular
                            font.pixelSize: Math.round(Settings.barHeight * 0.3 * Settings.fontScale)
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                    }
                }
            }
        }
    }
}
