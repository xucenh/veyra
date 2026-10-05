import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Greetd

ShellRoot {
    // Load the Matugen theme
    Matugen {
        id: matugen
    }

    FloatingWindow {
        id: root
        fullscreen: true
        color: matugen.background

        // State properties
        property string password: ""
        property string statusText: ""
        property bool isAuthenticating: false
        property bool sessionCreated: false

        // --- Clock Logic ---
        property string currentTime: ""
        
        Timer {
            id: clockTimer
            interval: 1000
            repeat: true
            running: true
            triggeredOnStart: true
            onTriggered: {
                root.currentTime = Qt.formatDateTime(new Date(), "hh:mm")
            }
        }

        // --- UI Layout ---
        ColumnLayout {
            id: column
            anchors.centerIn: parent
            spacing: 0

            // Clock
            Text {
                id: clockText
                text: root.currentTime
                color: matugen.on_background
                font.pixelSize: 64
                font.family: "Iosevka Nerd Font"
                Layout.alignment: Qt.AlignHCenter
            }

            // Spacing
            Item {
                Layout.preferredHeight: 50
            }

            // Password Row
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 10

                TextField {
                    id: passwordBox
                    color: matugen.on_primary_container
                    selectionColor: matugen.secondary
                    selectedTextColor: matugen.on_secondary

                    placeholderText: "Password"
                    placeholderTextColor: matugen.on_primary_container

                    font.family: "Iosevka Nerd Font"
                    font.pixelSize: 16

                    implicitWidth: 250
                    padding: 12

                    focus: true
                    enabled: !root.isAuthenticating
                    echoMode: TextInput.Password
                    inputMethodHints: Qt.ImhSensitiveData

                    onTextChanged: root.password = text
                    onAccepted: root.submitPassword()

                    background: Rectangle {
                        color: matugen.primary_container
                        radius: 100
                    }
                }

                Button {
                    text: "->"
                    padding: 12

                    font.family: "Iosevka Nerd Font"
                    font.pixelSize: 16
                    font.bold: true

                    focusPolicy: Qt.NoFocus
                    enabled: !root.isAuthenticating && root.password !== ""
                    onClicked: root.submitPassword()

                    contentItem: Text {
                        text: parent.text
                        font: parent.font
                        color: parent.enabled ? (parent.down ? matugen.primary : (parent.hovered ? matugen.on_primary_container : matugen.on_primary)) : matugen.on_outline
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }

                    background: Rectangle {
                        color: parent.enabled ? (parent.down ? matugen.on_primary : (parent.hovered ? matugen.primary_container : matugen.primary)) : matugen.outline
                        radius: 100
                    }
                }
            }

            // Spacing
            Item {
                Layout.preferredHeight: 10
            }

            // Status / Error Message
            Label {
                text: root.statusText
                visible: root.statusText !== ""
                font.family: "Iosevka Nerd Font"
                font.pixelSize: 14
                color: matugen.error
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

                    //"XDG_DATA_HOME=/home/xycenh/.local",
                    //"XDG_CONFIG_HOME=/home/xycenh/.config",
                    //"XDG_CACHE_HOME=/home/xycenh/.cache",
                    //"XDG_STATE_HOME=/home/xycenh/.local/state"
                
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
