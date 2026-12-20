import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: root
    property string output: ""
    property bool autoRun: true
    property bool active: true
    property int interval: 0
    property var command: []
    function run() {
        restartTimer.stop()
        if (!process.running) process.running = true
    }
    onActiveChanged: {
        if (active) {
            if (autoRun) run()
        } else {
            restartTimer.stop()
        }
    }
    Process {
        id: process
        command: root.command
        running: root.autoRun && root.active
        stdout: StdioCollector { onStreamFinished: root.output = text.trim() }
        onExited: if (root.interval > 0 && root.active) restartTimer.restart()
    }
    Timer {
        id: restartTimer
        interval: root.interval
        repeat: false
        onTriggered: if (root.active) process.running = true
    }
}
