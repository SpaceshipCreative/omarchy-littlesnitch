import QtQuick

// Persistent history is a strictly allowlisted sequence of times and event
// types. Even with session details enabled, no connection labels reach disk.
Item {
  id: log
  required property var prefs
  readonly property string mode: ["session", "day", "week"].includes(prefs.historyMode) ? prefs.historyMode : "off"
  readonly property bool recording: mode !== "off"
  readonly property bool persistent: mode === "day" || mode === "week"
  property bool showNames: false
  readonly property bool details: mode !== "off" && showNames
  readonly property var kinds: ["listed", "firstSeen", "burst", "review", "create", "remove",
    "ruleOn", "ruleOff", "listOn", "listOff", "filterOn", "filterOff"]
  property var entries: []
  property bool initialized: false

  function clean(events, now, showDetails) {
    if (mode === "off" || !Array.isArray(events)) return []
    const cutoff = mode === "day" ? now - 86400 : mode === "week" ? now - 604800 : 0
    const rows = []
    for (const e of events) {
      if (!e || !kinds.includes(e.kind) || !Number.isSafeInteger(e.at) || e.at <= cutoff || e.at > now) continue
      const row = {kind:e.kind, at:e.at}
      if (showDetails && typeof e.detail === "string") row.detail = e.detail.slice(0, 320)
      rows.push(row)
      if (rows.length === 100) break
    }
    return rows
  }

  function update(events, now = Math.floor(Date.now()/1000)) {
    entries = clean(events, now, details)
    const saved = (mode === "day" || mode === "week") && entries.length ? JSON.stringify(clean(entries, now, false)) : ""
    if (prefs.historyLog !== saved) {
      prefs.historyLog = saved
      prefs.sync()
    }
  }

  function load() {
    let saved = []
    if (persistent && prefs.historyLog.length <= 8192) {
      try { saved = JSON.parse(prefs.historyLog) } catch (_) {}
    }
    const now = Math.floor(Date.now()/1000)
    update(clean(saved, now, false), now)
    initialized = true
  }

  function record(events) {
    if (!recording) return
    const at = Math.floor(Date.now()/1000)
    const fresh = events.map(e => ({kind:e.kind, at, detail:details ? [e.app, e.name].filter(Boolean).join(" · ") : ""}))
    update(fresh.concat(entries), at)
  }

  function confirmed(kind, item, disabled) {
    const code = kind === "filter" ? (disabled ? "filterOff" : "filterOn")
      : kind === "rule" || kind === "list" ? kind + (item.disabled ? "On" : "Off") : kind
    record([{kind:code, app:item?.name, name:item?.remote}])
  }

  function clear() { update([]) }
  Component.onCompleted: load()
  onModeChanged: if (initialized) {
    if (mode === "off") showNames = false
    update(entries)
  }
  onDetailsChanged: if (initialized && !details) update(entries)
  Timer {
    running: log.persistent && log.entries.length > 0
    interval: 60000
    repeat: true
    onTriggered: log.update(log.entries)
  }
}
