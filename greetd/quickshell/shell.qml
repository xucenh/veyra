import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Greetd

// Lockscreen-style greeter. Clone of components/Lock/LockSurface.qml card
// (76 bold clock + date + pill password + error line + hint) over the
// current wallpaper. Colors from Matugen.qml next to this file (matugen
// template output, never hand-edit).
//
// Wallpaper: main config copies the active wallpaper to `wallpaper` next
// to this file on every Wallpapers.apply(); you copy this dir ->
// /etc/greetd/quickshell/ by hand. Extensionless — Qt sniffs the format,
// so png/jpg/webp all work. Relative source = works in both places with
// zero edits. Missing file -> solid background.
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
                font.family: "Iosevka Nerd Font"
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

                // Reset session state so the next submit creates a new session
                root.sessionCreated = false;
            }

            function onReadyToLaunch() {
                root.statusText = "Launching Hyprland...";

                // 1. Fetch the current environment variables.
                // We use "|| ''" to ensure it falls back to an empty string if the variable isn't set.
                var currentPath = Quickshell.env("PATH") || "";
                var currentXdg = Quickshell.env("XDG_DATA_DIRS") || "";

                // 2. Prepend your custom paths to the existing ones (just like $PATH:/new/path)
                var env = [
                    "PATH=/home/xycenh/.go/bin:/home/xycenh/.local/bin/rofi:/home/xycenh/.bun/bin:/home/xycenh/.opencode/bin:/usr/local/go/bin:/home/xycenh/.local/bin:/opt/rocm/bin:/home/xycenh/.cargo/bin:/usr/local/bin:/home/xycenh/.local/bin/osd:/home/xycenh/.local/bin/scripts:/usr/local/sbin:/usr/local/bin:/usr/bin:/usr/lib/jvm/default/bin:/usr/bin/site_perl:/usr/bin/vendor_perl:/usr/bin/core_perl" + currentPath,
                    "XDG_DATA_DIRS=/home/xycenh/.local/share:/usr/share:/usr/local/share:" + currentXdg,
                    "XDG_CONFIG_DIRS=/etc/xdg:/etc:/home/xycenh/.config"
                ];

                // 3. Launch with the dynamically built environment
                Greetd.launch(["start-hyprland"], env);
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
            passwordBox.forceActiveFocus();
        }
    }
}
