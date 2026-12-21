import QtQuick
import Quickshell
import "plugin" as P

ShellRoot {
  id: root
  property int notices: 0
  property string lastKind: ""
  property int step: 0
  property var client: null
  property var feed: ({dataFrame:{status:"online"}})
  readonly property var prefs: P.Snitch.prefs
  function openFeed(item) { client = item; return 5 }
  function closeFeed(channel) { client = null }
  function send(channel, request) { throw Error("unexpected monitor command") }
  function check(ok, what) {
    if (ok) return
    timer.stop()
    console.error("FAIL background", what)
    Qt.quit()
    throw Error(what)
  }
  function publish(stamp, app) {
    root.client.receive({channel:5, status:"online", stamp,
      peers:[{app, name:"mail.example.org", root:1, last:stamp}]})
  }

  function event(kind, n) {
    return {kind, app:"Browser", root:1, name:"peer" + n + ".example"}
  }

  P.Background {
    id: monitor
    store: root
    onNotify: kind => { root.notices++; root.lastKind = kind }
    onObserved: events => P.Snitch.history.record(events)
  }
  Timer {
    id: timer
    running: true
    repeat: true
    interval: 550
    onTriggered: {
      switch (++root.step) {
      case 1:
        root.check(!root.client && !root.notices, "off by default")
        P.Snitch.prefs.historyMode = "session"
        root.check(monitor.notificationsEnabled && monitor.noticeInterval === 14400 &&
                   !root.prefs.notifyFirstSeen, "quiet defaults")
        root.prefs.checkDestinations = true
        root.prefs.background = true
        break
      case 2:
        root.check(root.client && root.client.mode === "watch", "watch opened")
        root.publish(2000, "Browser")
        break
      case 3:
        root.check(root.notices === 1 && root.lastKind === "listed" && monitor.alerts.length === 1, "one match")
        root.publish(2005, "Browser")
        root.publish(2010, "Mail")
        root.check(root.notices === 1 && monitor.alerts.length === 2, "deduplication and throttle")
        root.check(P.Snitch.history.entries.length === 2, "history includes quiet alerts once")
        root.publish(2901, "Browser")
        break
      case 4:
        root.check(root.notices === 1 && monitor.alerts[0].stamp === 2901, "peer can reappear quietly")
        monitor.alert([root.event("listed", 0)], 5599)
        root.check(root.notices === 1, "default interval still quiet")
        root.prefs.noticeInterval = 3600
        root.prefs.notifyListed = false
        monitor.alert([root.event("listed", 1)], 5600)
        root.check(root.notices === 1, "list notices disabled")
        root.prefs.notifyListed = true
        monitor.alert([root.event("listed", 2)], 5600)
        root.check(root.notices === 2, "hourly boundary")
        root.prefs.live = false
        break
      case 5:
        root.check(!root.client && !monitor.alerts.length && !monitor.seen.size, "stopped")
        root.prefs.checkDestinations = false
        root.prefs.background = false
        root.prefs.behavior = true
        root.prefs.live = true
        break
      case 6:
        root.check(root.client?.mode === "behavior", "independent behavior")
        root.client.receive({channel:5,status:"online",stamp:9200,peers:[],
          events:[{kind:"firstSeen",app:"Browser",root:1,name:"new.example"}]})
        root.check(monitor.alerts.length === 1, "new peer")
        root.check(P.Snitch.history.entries[0]?.kind === "firstSeen", "new peer recorded")
        root.check(root.notices === 2, "individual destinations are quiet")
        monitor.alert([root.event("firstSeen", 2), root.event("burst", 3)], 9201)
        root.check(root.notices === 3 && root.lastKind === "burst", "one burst notification")
        monitor.alert([root.event("firstSeen", 4)], 9202)
        root.check(monitor.alerts[0].kind === "burst", "new peers do not bury bursts")
        monitor.resetBaseline()
        root.check(!monitor.alerts.length, "forget baseline")
        break
      case 7:
        root.check(root.client?.mode === "behavior", "relearn")
        monitor.alert([root.event("burst", 5)], 9300)
        root.check(root.notices === 3, "reset does not bypass limit")
        root.prefs.notifyFirstSeen = true
        root.prefs.notifyBursts = false
        root.prefs.noticeInterval = 900
        monitor.alert([root.event("firstSeen", 6)], 10100)
        root.check(root.notices === 3, "shared limit across types")
        monitor.alert([root.event("burst", 7), root.event("firstSeen", 8)], 10101)
        root.check(root.notices === 4 && root.lastKind === "firstSeen", "first eligible warning in batch")
        monitor.setNotifications(false)
        monitor.alert([root.event("firstSeen", 9)], 30000)
        root.check(root.notices === 4 && monitor.alerts.some(a => a.name === "peer9.example")
                   && P.Snitch.history.entries[0].kind === "firstSeen", "off preserves activity and history")
        root.prefs.notifyBursts = true
        monitor.alert([root.event("burst", 10)], 40000)
        root.check(root.notices === 4 && !monitor.canNotify, "off silences bursts")
        monitor.setNotifications(true)
        root.check(monitor.noticeInterval === 900 && monitor.canNotify, "restore previous interval")
        root.prefs.noticeInterval = 14400
        monitor.toggleMute()
        const until = root.prefs.muteUntil
        root.check(monitor.muted && until === monitor.clock + 28800, "eight hour mute")
        monitor.alert([root.event("firstSeen", 10)], until - 1)
        root.check(root.notices === 4, "muted")
        monitor.alert([root.event("firstSeen", 11)], until)
        root.check(root.notices === 5 && root.lastKind === "firstSeen", "mute expires")
        monitor.alert([root.event("firstSeen", 12)], until + 14399)
        root.check(root.notices === 5, "four hour interval")
        monitor.toggleMute()
        root.check(!monitor.muted && !root.prefs.muteUntil, "resume")
        root.prefs.checkDestinations = true
        root.prefs.background = true
        root.prefs.behavior = false
        break
      case 8:
        root.check(root.client?.mode === "watch", "behavior disabled")
        monitor.setNotifications(false)
        monitor.alert([root.event("listed", 13)], monitor.lastNotice + 50000)
        root.check(root.notices === 5, "off silences threat list matches")
        root.prefs.noticeInterval = 0
        root.prefs.desktopNotifications = true
        root.check(!monitor.notificationsEnabled && !monitor.canNotify, "legacy Off remains off")
        monitor.setNotifications(true)
        root.check(monitor.canNotify && monitor.noticeInterval === 14400, "enable after legacy Off")
        root.prefs.noticeInterval = 86400
        monitor.alert([root.event("listed", 14)], monitor.lastNotice + 86399)
        root.check(root.notices === 5, "daily limit")
        monitor.alert([root.event("listed", 15)], monitor.lastNotice + 86400)
        root.check(root.notices === 6, "next day")
        console.log("PASS background")
        Qt.quit()
      }
    }
  }
}
