import QtQuick

// Shared by all displays. Only the explicit list refresh in Settings can
// download anything. Background checks never invoke a model.
Item {
  id: observer
  required property var store
  readonly property bool enabledChecks: store.prefs.live && store.prefs.checkDestinations && store.prefs.background
  readonly property bool online: feed.dataFrame.status === "online"
  readonly property string status: !online ? "watchPaused" : lookup.result.error ? "checkError"
    : lookup.result.state === "expired" ? "expiredLists"
    : lookup.result.state === "missing" ? "missingLists" : "watchActive"
  property var alerts: []
  property var seen: new Map()
  property double lastNotice: 0
  property double checkedAt: 0
  property var batch: []
  signal notify()

  function clear() {
    alerts = []
    seen.clear()
    lastNotice = 0
  }

  function alert(events, stamp) {
    const fresh = []
    for (const event of events) {
      const key = JSON.stringify([event.kind, event.app, event.name])
      if ((seen.get(key) || 0) > stamp - 900) continue
      seen.delete(key)
      seen.set(key, stamp)
      if (seen.size > 1024) seen.delete(seen.keys().next().value)
      fresh.push(Object.assign({stamp}, event))
    }
    if (!fresh.length) return
    alerts = fresh.concat(alerts).slice(0, 12)
    if (!lastNotice || stamp - lastNotice >= 60) {
      lastNotice = stamp
      notify()
    }
  }

  function observe(frame) {
    if (frame.status !== "online") {
      lookup.request = null
      batch = []
      checkedAt = 0
      if (!enabledChecks) clear()
      return
    }
    const stamp = frame.stamp
    alerts = alerts.filter(a => a.stamp > stamp - 900)
    for (const [key, at] of seen) if (at <= stamp - 900) seen.delete(key)
    const peers = frame.peers || []
    const names = [...new Set(peers.map(p => p.name))].sort()
    const next = {action: "rows", names}
    batch = peers
    if (JSON.stringify(next) !== lookup.payload || stamp - checkedAt >= 60) {
      checkedAt = stamp
      lookup.run(next)
    } else if (!lookup.busy) {
      applyMatches()
    }
  }

  function applyMatches() {
    if (!online || !enabledChecks || lookup.result.state !== "ready") return
    const matches = new Set(lookup.result.matches)
    alert(batch.filter(p => matches.has(p.name)).map(p => ({kind:"listed", app:p.app, name:p.name})),
          feed.dataFrame.stamp)
  }

  LocalFeed {
    id: feed
    transport: observer.store
    wanted: observer.enabledChecks && observer.store.feed.dataFrame.status === "online"
    mode: "watch"
    onDataFrameChanged: observer.observe(dataFrame)
  }
  ProfileTask {
    id: lookup
    onBusyChanged: if (!busy) observer.applyMatches()
  }
}
