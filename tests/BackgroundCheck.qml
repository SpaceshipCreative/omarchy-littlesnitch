import QtQuick
import Quickshell
import "plugin" as P

ShellRoot {
  id: root
  property int notices: 0
  property int step: 0
  property var client: null
  property var feed: ({dataFrame:{status:"online"}})
  property var prefs: ({background:false, checkDestinations:true, live:true})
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

  P.Background {
    id: monitor
    store: root
    onNotify: root.notices++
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
        root.prefs = {live:true, checkDestinations:true, background:true}
        break
      case 2:
        root.check(root.client && root.client.mode === "watch", "watch opened")
        root.publish(2000, "Browser")
        break
      case 3:
        root.check(root.notices === 1 && monitor.alerts.length === 1, "one match")
        root.publish(2005, "Browser")
        root.publish(2010, "Mail")
        root.check(root.notices === 1 && monitor.alerts.length === 2, "deduplication and throttle")
        root.check(P.Snitch.history.entries.length === 2, "history includes quiet alerts once")
        root.publish(2901, "Browser")
        break
      case 4:
        root.check(root.notices === 2, "expired suppression")
        root.prefs = {live:false, checkDestinations:true, background:true}
        break
      case 5:
        root.check(!root.client && !monitor.alerts.length && !monitor.seen.size, "stopped")
        root.prefs = {live:true,checkDestinations:false,background:false,behavior:true}
        break
      case 6:
        root.check(root.client?.mode === "behavior", "independent behavior")
        root.client.receive({channel:5,status:"online",stamp:3000,peers:[],
          events:[{kind:"firstSeen",app:"Browser",root:1,name:"new.example"}]})
        root.check(monitor.alerts.length === 1, "new peer")
        root.check(P.Snitch.history.entries[0]?.kind === "firstSeen", "new peer recorded")
        monitor.resetBaseline()
        root.check(!monitor.alerts.length, "forget baseline")
        break
      case 7:
        root.check(root.client?.mode === "behavior", "relearn")
        root.prefs = {live:true,checkDestinations:true,background:true,behavior:false}
        break
      case 8:
        root.check(root.client?.mode === "watch", "behavior disabled")
        console.log("PASS background")
        Qt.quit()
      }
    }
  }
}
