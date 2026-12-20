import QtQuick
import Quickshell
import "plugin" as P

// Drives the shared activity feed against the stub bridge in feed.sh, with
// live bar updates on: a filter change the bridge never confirms.
ShellRoot {
  id: root
  property int step: 0
  function openFeed() { return 23 }
  function closeFeed() {}
  function send() {}
  P.LocalFeed {
    id: policy
    transport: root
    mode: "policies"
    wanted: true
  }

  function check(ok, label) {
    if (!ok) {
      timer.stop()
      console.error("FAIL feed", label)
      Qt.quit()
      throw Error(label)
    }
  }

  Timer {
    id: timer
    running: true
    repeat: true
    interval: 250
    onTriggered: {
      const feed = P.Snitch.feed
      const n = ++root.step
      if (n === 1) {
        const report = rule => policy.receive({status:"online", channel:23, rules:rule ? [rule] : []})
        const item = {name:"/bin/app",via:"",action:"deny",direction:1,scope:"hosts",
                      remote:"example.org",until:2000,port:"443",protocol:2}
        report(null)
        policy.change({kind:"create",item,before:[]})
        const saved = Object.assign({quick:true,disabled:false,id:1}, item)
        report(Object.assign({}, saved, {until:0}))
        root.check(!!policy.pending, "permanent cannot confirm timed rule")
        report(Object.assign({}, saved, {port:"Any"}))
        root.check(!!policy.pending, "wider port cannot confirm")
        report(Object.assign({}, saved, {protocol:4}))
        root.check(!!policy.pending, "wrong protocol cannot confirm")
        report(saved)
        root.check(!policy.pending, "exact lifetime confirmed")
        P.Snitch.bars = 1
        P.Snitch.popups = 1
      } else if (n === 4) {
        root.check(feed.dataFrame.status === "online", "online")
        P.Snitch.prefs.historyMode = "session"
        feed.change({kind: "filter", disabled: true})
        root.check(!!feed.pending, "pending change")
      } else if (n === 28) {
        // Past the five-second confirmation deadline.
        root.check(!feed.pending && feed.failed, "unconfirmed change")
        root.check(!P.Snitch.history.entries.length, "no history for failed change")
        P.Snitch.popups = 0
        root.check(feed.wanted, "live feed stays open")
        root.check(!feed.failed, "failure cleared when the popup closes")
      } else if (n === 32) {
        root.check(feed.dataFrame.status === "online", "reconnected")
        feed.change({kind: "filter", disabled: true})
        feed.receive({channel:feed.channel, status:"online", disabled:true})
        root.check(P.Snitch.history.entries[0]?.kind === "filterOff", "confirmed filter change")
        console.log("PASS feed, unconfirmed change and popup close")
        Qt.quit()
      }
    }
  }
}
