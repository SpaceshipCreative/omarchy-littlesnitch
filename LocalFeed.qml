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
  signal reviewed(var result)
  signal applied(string kind, var item, bool disabled)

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
    const kind = pending.kind
    const item = pending.item
    if (kind === "preview") {
      if (!update.review) return
      deadline.stop()
      pending = null
      reviewed(update.review)
      return
    }
    let confirmed
    if (kind === "create") {
      confirmed = update.rules.some(r => r.quick && !r.disabled && !pending.before.includes(r.id)
        && ["name", "via", "direction", "action", "scope", "remote", "until", "port", "protocol"]
          .every(key => item[key] === r[key]))
    } else if (kind === "remove") {
      confirmed = !update.truncated && !update.rules.some(r => r.id === item.id)
    } else {
      confirmed = kind === "filter" ? update.disabled === pending.disabled
        : (kind === "rule" ? update.rules : update.lists).some(
          r => r.id === item.id && r.disabled !== item.disabled)
    }
    if (confirmed) {
      const disabled = pending.disabled === true
      deadline.stop()
      pending = null
      applied(kind, item, disabled)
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
