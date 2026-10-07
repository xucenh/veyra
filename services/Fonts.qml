pragma Singleton

import QtQuick
import Quickshell

// Font roles for the whole shell. `regular` is the app-wide default (set on
// the QApplication in shell.qml); `fixed` is for spots where every glyph must
// have identical advance (clock digits, kb layout code, WxH label, seek
// times). `icons` stays on the Nerd Font variant for glyph codepoints.
//
// Families are owned by Settings (persisted in settings.json); these are
// compatibility aliases so the 28 `Fonts.*` call sites keep working.
Singleton {
    id: root

    readonly property string regular: Settings.fontRegular
    readonly property string fixed: Settings.fontFixed
    readonly property string icons: Settings.fontIcons
}
