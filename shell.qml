//@ pragma UseQApplication

import QtQuick
import Quickshell
import Quickshell.Io

import qs.services
import qs.components.Bar

ShellRoot {
    readonly property string qsnative: Quickshell.shellDir + "/qsnative/target/release/qsnative"

    Process {
        id: readProcess
        command: [qsnative, "read"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: Colors.applyJson(this.text)
        }
    }

    Process {
        id: watchDaemon
        command: [qsnative, "watch"]
        running: true
    }

    Variants {
        model: Quickshell.screens
        Bar {}
    }
}
