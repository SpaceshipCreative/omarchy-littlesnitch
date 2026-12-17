import QtQuick
import Quickshell
import "plugin" as P

// Drives the shared activity feed against the stub bridge in feed.sh, with
// live bar updates on: a filter change the bridge never confirms.
ShellRoot {
  id: root
  property int step: 0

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
        P.Snitch.bars = 1
        P.Snitch.popups = 1
      } else if (n === 4) {
        root.check(feed.dataFrame.status === "online", "online")
        feed.change({kind: "filter", disabled: true})
        root.check(!!feed.pending, "pending change")
      } else if (n === 28) {
        // Past the five-second confirmation deadline.
        root.check(!feed.pending && feed.failed, "unconfirmed change")
        P.Snitch.popups = 0
        root.check(feed.wanted, "live feed stays open")
        root.check(!feed.failed, "failure cleared when the popup closes")
      } else if (n === 32) {
        root.check(feed.dataFrame.status === "online", "reconnected")
        console.log("PASS feed, unconfirmed change and popup close")
        Qt.quit()
      }
    }
  }
}
