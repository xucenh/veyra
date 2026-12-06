import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as B
import QtQuick.Layouts
import QtQuick.Templates as T
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd

// Lockscreen-style greeter. Clone of components/Lock/LockSurface.qml card
// (76 bold clock + date + session dropdown + pill password + error line +
// hint) over the current wallpaper. Colors from Matugen.qml next to this
// file (matugen template output, never hand-edit).
//
// Wallpaper: main config copies the active wallpaper to `wallpaper` next
// to this file on every Wallpapers.apply(); you copy this dir ->
// /etc/greetd/quickshell/ by hand. Extensionless — Qt sniffs the format,
// so png/jpg/webp all work. Relative source = works in both places with
// zero edits. Missing file -> solid background.
//
// Sessions: scanned from the wayland-sessions and xsessions dirs at boot (see
// sessionScan below); uwsm-managed and Hidden/NoDisplay entries are
// skipped, and the pick is stored as a desktop id in
// /etc/greetd/quickshell/selection. That file is a root-side prerequisite:
// it must exist, owned greeter:greeter mode 600, because the `greeter` user
// cannot create files in the root-owned dir. Missing/unreadable/invalid/
// unwritable -> first session after sorting. Nothing from that file is ever
// executed: the launched command always comes from the .desktop files.
ShellRoot {
    Matugen {
        id: matugen
    }

    FloatingWindow {
        id: root
        fullscreen: true
        color: matugen.background

        property string password: ""
        property string statusText: ""
        property bool isAuthenticating: false
        property bool sessionCreated: false

        // Scanned session list: [{ id, name, exec }]
        property var sessions: []
        property bool sessionsLoaded: false
        property string storedId: "" // from the selection file
        property string pickedId: "" // this boot's pick; "" = use stored/default

        SystemClock {
            id: clock
            precision: SystemClock.Minutes
        }

        Image {
            anchors.fill: parent
            // Relative: resolves next to THIS file, so the repo clone and
            // the /etc/greetd copy work with zero edits.
            source: "wallpaper"
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
        }

        Rectangle {
            anchors.fill: parent
            color: "black"
            opacity: 0.35
        }

        // Click anywhere to focus the password box.
        MouseArea {
            anchors.fill: parent
            onClicked: passwordBox.forceActiveFocus()
        }

        ColumnLayout {
            id: column
            anchors.centerIn: parent
            width: 340
            spacing: 10

            Text {
                text: Qt.formatDateTime(clock.date, "HH:mm")
                color: matugen.on_background
                font.pixelSize: 76
                font.bold: true
                font.family: "Iosevka Fixed"
                Layout.alignment: Qt.AlignHCenter
            }

            Text {
                text: Qt.formatDateTime(clock.date, "dddd, MMMM d")
                color: matugen.on_surface_variant
                font.pixelSize: 17
                font.family: "Iosevka Nerd Font"
                Layout.alignment: Qt.AlignHCenter
            }

            Item {
                Layout.preferredHeight: 10
            }

            // Session dropdown. Inline clone of components/Networking/QsComboBox.qml
            // (pill 42 high, face text at the 16px field margin, nerd-font
            // chevron) — the greeter is a separate config root, so qs.components
            // and qs.services (Colors/Fonts/Settings) are not importable here.
            Item {
                id: sessionBox
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 340
                Layout.preferredHeight: 42
                // Hidden only once we know the scan found nothing at all.
                visible: !root.sessionsLoaded || root.sessions.length > 0

                // Qt "Basic" style, imported qualified, so the platform QQC2
                // style (org.kde.desktop here) can never touch it.
                B.ComboBox {
                    id: combo
                    anchors.fill: parent
                    enabled: root.sessions.length > 0 && !root.isAuthenticating
                    hoverEnabled: true
                    model: root.sessions
                    padding: 0

                    // Source of truth is root.selectedIndex; stray internal
                    // currentIndex changes (arrow keys, dismiss) are reverted.
                    property bool _sync: false

                    function _push() {
                        _sync = true;
                        combo.currentIndex = root.selectedIndex;
                        _sync = false;
                    }

                    onCurrentIndexChanged: {
                        if (!_sync && !popup.visible)
                            _push();
                    }

                    onActivated: (i) => {
                        root.pickedId = root.sessions[i].id;
                        root.persistSelection();
                    }

                    Component.onCompleted: _push()

                    // Empty: the face below draws the label at a fixed margin.
                    contentItem: Item {}

                    background: Rectangle {
                        radius: combo.height / 2
                        color: combo.enabled && combo.hovered ? matugen.surface_container_highest : matugen.surface_container_high
                        border.width: 1
                        border.color: combo.popup.visible ? matugen.primary : matugen.outline_variant
                    }

                    delegate: B.ItemDelegate {
                        id: del
                        required property int index

                        width: combo.width - 8
                        height: 34
                        hoverEnabled: true
                        highlighted: combo.highlightedIndex === del.index
                        padding: 0

                        background: Rectangle {
                            radius: del.height / 2
                            color: (del.hovered || del.highlighted || del.down) ? matugen.surface_container_high : "transparent"
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 16
                            anchors.right: parent.right
                            anchors.rightMargin: 16
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.sessions[del.index] ? root.sessions[del.index].name : ""
                            color: combo.currentIndex === del.index ? matugen.primary : matugen.on_surface
                            font.family: "Iosevka Nerd Font"
                            font.pixelSize: 16
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                    }

                    popup: B.Popup {
                        y: combo.height + 4
                        width: combo.width
                        implicitHeight: Math.min(root.sessions.length, 6) * 34 + 8
                        padding: 4
                        modal: true
                        dim: false
                        closePolicy: T.Popup.CloseOnEscape | T.Popup.CloseOnPressOutside

                        background: Rectangle {
                            radius: 10
                            color: matugen.surface_container_highest
                            border.width: 1
                            border.color: matugen.outline_variant
                        }

                        contentItem: ListView {
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: combo.popup.visible ? combo.delegateModel : null
                        }

                        // Picked or dismissed: hand focus back so Enter logs in.
                        onClosed: passwordBox.forceActiveFocus()
                    }
                }

                Text {
                    anchors.left: combo.left
                    anchors.leftMargin: 16
                    anchors.right: combo.right
                    anchors.rightMargin: 34
                    anchors.verticalCenter: combo.verticalCenter
                    text: root.selectedSession
                        ? root.selectedSession.name
                        : (root.sessionsLoaded ? "No sessions" : "Scanning…")
                    color: combo.enabled ? matugen.on_surface : matugen.on_surface_variant
                    font.family: "Iosevka Nerd Font"
                    font.pixelSize: 17
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\u{f0140}"
                    rotation: combo.popup.visible ? 180 : 0
                    color: matugen.on_surface_variant
                    font.family: "Iosevka Nerd Font"
                    font.pixelSize: 14

                    Behavior on rotation {
                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }
                }
            }

            // Pill password field (inline PasswordField clone; greeter is a
            // separate config root so qs.components is not importable here).
            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 340
                Layout.preferredHeight: 42
                radius: height / 2
                color: matugen.surface_container_high
                border.width: 1
                border.color: matugen.primary

                Text {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    visible: passwordBox.text.length === 0
                    elide: Text.ElideRight
                    text: "Password"
                    color: matugen.on_surface_variant
                    font.family: "Iosevka Nerd Font"
                    font.pixelSize: 16
                }

                TextInput {
                    id: passwordBox
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    focus: true
                    enabled: !root.isAuthenticating
                    echoMode: TextInput.Password
                    inputMethodHints: Qt.ImhSensitiveData
                    color: matugen.on_surface
                    selectionColor: matugen.primary
                    selectedTextColor: matugen.on_primary
                    font.family: "Iosevka Nerd Font"
                    font.pixelSize: 17
                    clip: true
                    onTextChanged: root.password = text
                    onAccepted: root.submitPassword()
                }
            }

            Label {
                text: root.statusText
                visible: root.statusText !== ""
                font.family: "Iosevka Nerd Font"
                font.pixelSize: 14
                color: matugen.error
                Layout.alignment: Qt.AlignHCenter
            }

            Text {
                text: "press Enter to log in"
                color: matugen.on_surface_variant
                font.family: "Iosevka Nerd Font"
                font.pixelSize: 12
                Layout.alignment: Qt.AlignHCenter
            }
        }

        // --- Session discovery ---

        // One shell pass over the wayland-sessions and xsessions dirs,
        // printing `id<TAB>name<TAB>exec<TAB>type` (sorted/deduped/validated
        // in QML). System dirs only: the greeter's HOME is /, so
        // ~/.local/share/...-sessions would be nonsense.
        Process {
            id: sessionScan
            running: false
            command: [
                "/bin/sh", "-c", [
                    "for d in /usr/local/share/wayland-sessions /usr/share/wayland-sessions /usr/local/share/xsessions /usr/share/xsessions; do",
                    "  [ -d \"$d\" ] || continue",
                    "  case $d in */wayland-sessions) kind=Wayland ;; *) kind=X11 ;; esac",
                    "  for f in \"$d\"/*.desktop; do",
                    "    [ -f \"$f\" ] || continue",
                    "    id=${f##*/}; id=${id%.desktop}",
                    "    case $id in *uwsm*) continue ;; esac",
                    "    name= exec= skip=",
                    "    while IFS= read -r l; do",
                    "      case $l in",
                    "        Hidden=true|NoDisplay=true) skip=1 ;;",
                    "        Name=*) [ -n \"$name\" ] || name=${l#Name=} ;;",
                    "        Exec=*) [ -n \"$exec\" ] || exec=${l#Exec=} ;;",
                    "      esac",
                    "    done < \"$f\"",
                    "    [ -n \"$skip\" ] && continue",
                    "    [ -n \"$name\" ] && [ -n \"$exec\" ] || continue",
                    "    case $exec in *uwsm*) continue ;; esac",
                    "    case $exec in",
                    "      *%[fFuUickdDnNvm]*) exec=$(printf '%s' \"$exec\" | sed 's/ *%[a-zA-Z]//g') ;;",
                    "    esac",
                    "    printf '%s\\t%s\\t%s\\t%s\\n' \"$id\" \"$name\" \"$exec\" \"$kind\"",
                    "  done",
                    "done"
                ].join("\n")
            ]
            stdout: StdioCollector {
                id: sessionScanOut
                waitForEnd: true
            }
            onExited: root.parseSessions(sessionScanOut.text)
        }

        // Remembered pick. atomicWrites is off: the temp-file dance needs
        // write access to the root-owned dir. Save failures are ignored —
        // the greeter then just falls back to the first session next boot.
        FileView {
            id: selectionFile
            path: "/etc/greetd/quickshell/selection"
            atomicWrites: false
            onLoaded: root.storedId = selectionFile.text().trim()
        }

        function parseSessions(output) {
            var list = [];
            var lines = output.split("\n");
            for (var i = 0; i < lines.length; i++) {
                var parts = lines[i].split("\t");
                if (parts.length !== 4)
                    continue;
                var id = parts[0].trim();
                var name = parts[1].trim();
                var exec = parts[2].trim();
                var type = parts[3].trim();
                if (id === "" || name === "" || exec === "")
                    continue;
                if (type !== "Wayland" && type !== "X11")
                    continue;
                if (root.hasSession(list, id))
                    continue; // earlier dir wins: local before system
                list.push({ id: id, name: name, exec: exec, type: type });
            }
            // Same display name on both backends (e.g. GNOME Xorg/Wayland):
            // tag the type so the rows stay distinguishable.
            var seen = {};
            for (var j = 0; j < list.length; j++)
                seen[list[j].name] = (seen[list[j].name] || 0) + 1;
            for (var k = 0; k < list.length; k++) {
                if (seen[list[k].name] > 1)
                    list[k].name = list[k].name + " (" + list[k].type + ")";
            }
            list.sort(function (a, b) {
                var x = a.name.toLowerCase();
                var y = b.name.toLowerCase();
                return x < y ? -1 : (x > y ? 1 : 0);
            });
            root.sessions = list;
            root.sessionsLoaded = true;
        }

        function hasSession(list, id) {
            for (var i = 0; i < list.length; i++) {
                if (list[i].id === id)
                    return true;
            }
            return false;
        }

        function sessionById(id) {
            if (!id)
                return null;
            for (var i = 0; i < root.sessions.length; i++) {
                if (root.sessions[i].id === id)
                    return root.sessions[i];
            }
            return null;
        }

        readonly property var selectedSession: root.sessionById(root.pickedId) || root.sessionById(root.storedId) || root.sessions[0] || null

        readonly property int selectedIndex: {
            if (!root.selectedSession)
                return -1;
            for (var i = 0; i < root.sessions.length; i++) {
                if (root.sessions[i] === root.selectedSession)
                    return i;
            }
            return -1;
        }

        // Only used to keep the control in sync when the list arrives late.
        onSelectedIndexChanged: combo._push()

        function persistSelection() {
            var session = root.selectedSession;
            if (!session)
                return;
            selectionFile.setText(session.id + "\n");
            selectionFile.writeAdapter();
        }

        // --- Greetd Logic ---

        function submitPassword() {
            if (!Greetd.available) {
                root.statusText = "Greetd is not available!";
                return;
            }

            root.isAuthenticating = true;
            root.statusText = "";

            if (!root.sessionCreated) {
                // First time submitting, create the session for the hardcoded user
                Greetd.createSession("xycenh");
                root.sessionCreated = true;
            } else {
                // Session already created and waiting for password response
                Greetd.respond(root.password);
            }
        }

        Connections {
            target: Greetd

            function onAuthMessage(message, error, responseRequired, echoResponse) {
                if (responseRequired) {
                    // The greeter is asking for the password
                    Greetd.respond(root.password);
                } else if (error) {
                    root.statusText = message;
                } else {
                    root.statusText = message;
                }
            }

            function onAuthFailure(message) {
                root.statusText = "Failed: " + message;
                root.isAuthenticating = false;
                root.password = "";
                passwordBox.text = "";
                passwordBox.forceActiveFocus();

                // Reset session state so the next submit creates a new session.
                // The session pick is deliberately left alone.
                root.sessionCreated = false;
            }

            function onReadyToLaunch() {
                var session = root.selectedSession;
                root.statusText = "Launching " + (session ? session.name : "session") + "...";

                // No environment array: greetd adds what we pass to the PAM
                // environment (see greetd-ipc(7) "adding the supplied
                // environment to that created by PAM") and then runs the
                // command itself as `/bin/sh -c "exec <cmd>"`, sourcing
                // /etc/profile first (source_profile defaults to true), so
                // PATH/HOME/SHELL come from PAM + the shell profiles. Passing
                // no `sh -c` wrapper of our own either, for the same reason.
                //
                // The old greeter env array, kept in case a session really
                // needs it again (it costs the session nothing today, but it
                // also pushes ~/.local/share & ~/.config into XDG_DATA_DIRS /
                // XDG_CONFIG_DIRS, which /etc/profile does not):
                //   var env = [
                //       "PATH=/home/xycenh/.go/bin:/home/xycenh/.local/bin/rofi:/home/xycenh/.bun/bin:/home/xycenh/.opencode/bin:/usr/local/go/bin:/home/xycenh/.local/bin:/opt/rocm/bin:/home/xycenh/.cargo/bin:/usr/local/bin:/home/xycenh/.local/bin/osd:/home/xycenh/.local/bin/scripts:/usr/local/sbin:/usr/local/bin:/usr/bin:/usr/lib/jvm/default/bin:/usr/bin/site_perl:/usr/bin/vendor_perl:/usr/bin/core_perl" + (Quickshell.env("PATH") || ""),
                //       "XDG_DATA_DIRS=/home/xycenh/.local/share:/usr/share:/usr/local/share:" + (Quickshell.env("XDG_DATA_DIRS") || ""),
                //       "XDG_CONFIG_DIRS=/etc/xdg:/etc:/home/xycenh/.config"
                //   ];
                // ...then: Greetd.launch([cmd], env);

                // Command comes from the .desktop files, never from the
                // writable selection file. Empty list (scan still running or
                // found nothing) falls back to the old hardcoded launcher.
                //
                // An xsessions .desktop Exec starts only the client; greetd
                // starts no display server, so X11 picks go through startx
                // (with client args it skips ~/.xinitrc, so the picked client
                // is exactly what runs). XDG_SESSION_TYPE is merged into the
                // PAM environment for X11 so portals/session helpers agree;
                // Wayland picks keep the command they always had.
                var cmd = (session ? session.exec : "start-hyprland") + " >/dev/null 2>&1";
                if (session && session.type === "X11")
                    Greetd.launch(["startx " + cmd], ["XDG_SESSION_TYPE=x11"]);
                else
                    Greetd.launch([cmd]);
            }

            function onError(error) {
                root.statusText = "Error: " + error;
                root.isAuthenticating = false;
            }

            function onLaunched() {
                root.statusText = "Session launched! Exiting...";
            }
        }

        // Initialize on startup
        Component.onCompleted: {
            if (!Greetd.available) {
                root.statusText = "Greetd not available. Test mode?";
            }
            sessionScan.running = true;
            passwordBox.forceActiveFocus();
        }
    }
}
