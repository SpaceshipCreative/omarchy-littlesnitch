import QtQuick
import Quickshell.Io

// One short-lived helper per distinct selection. Repeated traffic snapshots
// don't restart inference. Unloading cancels work and discards late replies.
Loader {
  id: task
  property var request: null
  readonly property string payload: request ? JSON.stringify(request) : ""
  property var result: ({})
  property bool busy: false
  active: false
  visible: false
  onPayloadChanged: restart()

  function run(job) {
    if (payload === JSON.stringify(job)) restart()
    else request = job
  }

  function restart() {
    delay.stop()
    deadline.stop()
    active = false
    result = ({})
    busy = !!payload
    if (busy) delay.restart()
  }

  function finish(failed) {
    deadline.stop()
    if (failed || !Object.keys(result).length)
      result = Object.assign({}, result, result.facts ? {modelError: true} : {error: true})
    busy = false
  }

  Timer {
    id: delay
    interval: 250
    onTriggered: {
      deadline.start()
      task.active = true
    }
  }
  Timer {
    id: deadline
    interval: 58000
    onTriggered: { task.active = false; task.finish(true) }
  }
  sourceComponent: Process {
    id: worker
    command: ["/usr/bin/python3", "-I", "-S",
      decodeURIComponent(Qt.resolvedUrl("profile_connection.py").toString().replace(/^file:\/\//, ""))]
    running: true
    stdinEnabled: true
    onStarted: {
      write(task.payload + "\n")
      stdinEnabled = false
    }
    stdout: SplitParser {
      onRead: line => {
        if (task.item !== worker || line.length > 16384) return
        try {
          task.result = Object.assign({}, task.result, JSON.parse(line))
        } catch (_) { task.finish(true) }
      }
    }
    onExited: code => { if (task.item === worker) task.finish(code !== 0) }
  }
}
