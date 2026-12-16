import QtQuick

// A logical view of the shared backend. Only the primary feed owns its lifetime.
Item {
  id: feed
  required property var transport
  required property string mode
  required property bool wanted
  property int channel: -1
  property var dataFrame: ({status: "idle"})
  property var pending: null
  property bool failed: false

  function start() {
    if (!wanted || channel >= 0) return
    retry.stop()
    dataFrame = {status: "connecting"}
    channel = transport.openFeed(feed)
    if (channel < 0) disconnected()
  }

  function stop() {
    retry.stop()
    deadline.stop()
    if (channel >= 0 && transport) transport.closeFeed(channel)
    channel = -1
    pending = null
    dataFrame = {status: "idle"}
  }

  function change(request) {
    if (!wanted || channel < 0 || dataFrame.status !== "online" || pending) return
    failed = false
    pending = request
    send(request)
    deadline.restart()
  }

  function send(request) {
    if (wanted && channel >= 0 && dataFrame.status === "online")
      transport.send(channel, request)
  }

  function disconnected(restricted) {
    if (!wanted) return
    if (pending) {
      failed = true
      pending = null
      deadline.stop()
    }
    channel = -1
    dataFrame = {status: restricted ? "restricted" : "offline"}
    if (!restricted) retry.restart()
  }

  function receive(update) {
    if (!wanted || update.channel !== channel) return
    if (update.status !== "online") {
      disconnected(update.status === "restricted")
      return
    }
    dataFrame = update
    if (!pending) return
    const confirmed = pending.kind === "filter" ? update.disabled === pending.disabled
      : (pending.kind === "rule" ? update.rules : update.lists).some(
        r => r.id === pending.item.id && r.disabled !== pending.item.disabled)
    if (confirmed) {
      deadline.stop()
      pending = null
    }
  }

  function refresh() {
    stop()
    if (wanted) Qt.callLater(start)
  }

  onWantedChanged: {
    if (wanted) Qt.callLater(start)
    else {
      stop()
      failed = false
    }
  }
  Component.onCompleted: if (wanted) start()
  Component.onDestruction: stop()

  Timer {
    id: deadline
    interval: 5000
    onTriggered: {
      feed.failed = true
      feed.refresh()
    }
  }

  Timer { id: retry; interval: 10000; onTriggered: feed.start() }
}
