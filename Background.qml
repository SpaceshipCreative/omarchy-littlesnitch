import QtQuick

// Shared by all displays. Only the explicit list refresh in Settings can
// download anything. Background checks never invoke a model.
Item {
  id: observer
  required property var store
  readonly property bool enabledChecks: store.prefs.live && store.prefs.checkDestinations && store.prefs.background
  readonly property bool behavior: store.prefs.live && !!store.prefs.behavior
  readonly property bool learning: !!feed.dataFrame.learning
  onEnabledChecksChanged: if (!enabledChecks) {
    lookup.request = null
    batch = []
    alerts = alerts.filter(a => a.kind !== "listed")
  }
  readonly property bool online: feed.dataFrame.status === "online"
  readonly property string status: !online ? "watchPaused" : lookup.result.error ? "checkError"
    : lookup.result.state === "expired" ? "expiredLists"
    : lookup.result.state === "missing" ? "missingLists" : "watchActive"
  property var alerts: []
  property var seen: new Map()
  readonly property var intervals: [900, 3600, 14400, 86400]
  readonly property int noticeInterval: intervals.includes(store.prefs.noticeInterval) ? store.prefs.noticeInterval : 0
  // In 1.5.1 a zero interval meant Off. Keep that choice until the user opts in.
  readonly property bool notificationsEnabled: store.prefs.desktopNotifications && noticeInterval > 0
  readonly property bool canNotify: notificationsEnabled &&
    (wantsNotice("listed") || wantsNotice("burst") || wantsNotice("firstSeen"))
  property double clock: Math.floor(Date.now() / 1000)
  readonly property bool muted: notificationsEnabled && store.prefs.muteUntil > clock
  property double lastNotice: 0
  property double checkedAt: 0
  property var batch: []
  signal notify(string kind)
  signal observed(var events)

  Timer {
    running: observer.muted
    repeat: true
    interval: 30000
    onTriggered: observer.clock = Math.floor(Date.now() / 1000)
  }

  function setNotifications(enabled) {
    store.prefs.desktopNotifications = enabled
    if (!enabled) store.prefs.muteUntil = 0
    else if (!noticeInterval) store.prefs.noticeInterval = 14400
  }

  function toggleMute() {
    const resume = muted
    clock = Math.floor(Date.now() / 1000)
    store.prefs.muteUntil = resume ? 0 : clock + 8 * 3600
  }

  function wantsNotice(kind) {
    if (kind === "listed") return enabledChecks && store.prefs.notifyListed
    if (kind === "burst") return behavior && store.prefs.notifyBursts
    if (kind === "firstSeen") return behavior && store.prefs.notifyFirstSeen
    return false
  }

  function clear() {
    alerts = []
    seen.clear()
  }

  function alert(events, stamp) {
    const fresh = []
    for (const event of events) {
      const key = JSON.stringify([event.kind, event.root, event.app, event.name])
      if ((seen.get(key) || 0) > stamp - 900) continue
      seen.delete(key)
      seen.set(key, stamp)
      if (seen.size > 1024) seen.delete(seen.keys().next().value)
      fresh.push(Object.assign({stamp}, event))
    }
    if (!fresh.length) return
    // Keep list matches and bursts visible even while routine peers arrive.
    const importantFirst = (a,b) => Number(a.kind === "firstSeen") - Number(b.kind === "firstSeen")
    fresh.sort(importantFirst)
    observed(fresh)
    alerts = fresh.concat(alerts).sort(importantFirst).slice(0, 12)

    // The limit is shared across all windows, event types and reconnects.
    // Quiet events never consume a slot or queue a notification for later.
    if (!canNotify || stamp < store.prefs.muteUntil ||
        (lastNotice && stamp - lastNotice < noticeInterval)) return
    const event = fresh.find(e => wantsNotice(e.kind))
    if (!event) return
    lastNotice = stamp
    notify(event.kind)
  }

  function observe(frame) {
    if (frame.status !== "online") {
      lookup.request = null
      batch = []
      checkedAt = 0
      if (!enabledChecks && !behavior) clear()
      return
    }
    const stamp = frame.stamp
    alerts = alerts.filter(a => a.stamp > stamp - 900)
    for (const [key, at] of seen) if (at <= stamp - 900) seen.delete(key)
    const peers = frame.peers || []
    if (behavior && frame.events?.length) alert(frame.events, stamp)
    if (!enabledChecks) return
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
    alert(batch.filter(p => matches.has(p.name)).map(p => ({kind:"listed", root:p.root, app:p.app, name:p.name})),
          feed.dataFrame.stamp)
  }

  function resetBaseline() {
    alerts = alerts.filter(a => a.kind === "listed")
    for (const key of seen.keys()) if (JSON.parse(key)[0] !== "listed") seen.delete(key)
    if (feed.wanted) feed.refresh()
  }

  LocalFeed {
    id: feed
    transport: observer.store
    wanted: (observer.enabledChecks || observer.behavior) && observer.store.feed.dataFrame.status === "online"
    mode: observer.behavior ? "behavior" : "watch"
    onModeChanged: if (channel >= 0) observer.resetBaseline()
    onDataFrameChanged: observer.observe(dataFrame)
  }
  ProfileTask {
    id: lookup
    onBusyChanged: if (!busy) observer.applyMatches()
  }
}
