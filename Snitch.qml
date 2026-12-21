pragma Singleton
import QtQuick
import QtCore
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Display.js" as Display

Singleton {
  id: store
  property int bars: 0
  property int popups: 0
  readonly property alias prefs: settings
  readonly property alias feed: activity
  readonly property alias monitor: monitor
  readonly property alias history: history
  property var subscribers: ({})
  property int nextChannel: 1
  property bool stopping: false

  // Live bar updates keep this feed open after the popup closes. Forget an
  // unconfirmed change then, as stopping the feed does with them off.
  onPopupsChanged: if (!popups) activity.failed = false

  Settings {
    id: settings
    location: "file://" + (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config")
              + "/omarchy/spacedragon.littlesnitch.ini"
    property string display: "chart"
    property bool rates: false
    property bool live: true
    property bool flash: true
    property bool checkDestinations: false
    property bool background: false
    property bool behavior: false
    property bool desktopNotifications: true
    property int noticeInterval: 14400
    property bool notifyListed: true
    property bool notifyBursts: true
    property bool notifyFirstSeen: false
    property double muteUntil: 0
    property string historyMode: "off"
    property string historyLog: ""
    property bool useOllama: false
    property string modelName: "qwen3:1.7b"
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  SecurityHistory { id: history; prefs: settings }
  Background {
    id: monitor
    store: store
    onObserved: events => history.record(events)
    onNotify: kind => Quickshell.execDetached(["omarchy-notification-send", "--transient", "-u", "normal",
      "Little Snitch", Display.safe(strings.t("notice_" + kind))])
  }

  LocalFeed {
    id: activity
    transport: store
    wanted: store.bars > 0 && (settings.live || store.popups > 0)
    mode: "activity"
    onApplied: (kind, item, disabled) => history.confirmed(kind, item, disabled)
  }

  function send(channel, request) {
    if (reader.running && !stopping)
      reader.write(JSON.stringify(Object.assign({}, request, {channel: channel})) + "\n")
  }

  function openFeed(client) {
    if (client.mode === "activity") {
      if (!stopping && !reader.running) reader.running = true
      return 0
    }
    if (stopping || !reader.running || activity.dataFrame.status !== "online") return -1
    const channel = nextChannel++
    subscribers[channel] = client
    send(channel, {kind: "subscribe", mode: client.mode})
    return channel
  }

  function closeFeed(channel) {
    if (channel === 0) {
      if (reader && reader.running) {
        stopping = true
        reader.running = false
      }
    } else {
      delete subscribers[channel]
      send(channel, {kind: "unsubscribe"})
    }
  }

  function dispatch(line) {
    if (stopping || line.length > 1500000) return
    let update
    try { update = JSON.parse(line) } catch (_) { return }
    if (!update || !Number.isInteger(update.channel)) return
    const client = update.channel === 0 ? activity : subscribers[update.channel]
    if (update.status !== "online") delete subscribers[update.channel]
    if (client) client.receive(update)
  }

  Process {
    id: reader
    command: [decodeURIComponent(Qt.resolvedUrl("snitch-bridge").toString().replace(/^file:\/\//, ""))]
    stdinEnabled: true
    stdout: SplitParser { onRead: line => store.dispatch(line) }
    onExited: {
      store.subscribers = ({})
      if (store.stopping) {
        store.stopping = false
        if (activity.wanted && activity.channel === 0) reader.running = true
      } else if (activity.channel === 0) {
        activity.disconnected(false)
      }
    }
  }

  function amount(bytes, rate) {
    let value = Math.max(0, Number(bytes) || 0)
    const units = ["B", "kB", "MB", "GB", "TB", "PB"]
    let i = 0
    while (value >= 999.5 && i < units.length - 1) {
      value /= 1000
      ++i
    }
    return Commons.I18n.formatNumber(value, i && value < 10 ? 1 : 0) + " " + units[i] + (rate ? "/s" : "")
  }

  function openMonitor() {
    Quickshell.execDetached(["omarchy-launch-or-focus-webapp", "^Little Snitch for Linux", "http://localhost:3031/"])
  }
}
