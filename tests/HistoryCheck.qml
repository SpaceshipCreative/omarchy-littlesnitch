import QtQuick
import Quickshell
import "plugin" as P

ShellRoot {
  id: test
  function check(ok, label) {
    if (!ok) {
      console.error("FAIL history", label)
      Qt.quit()
      throw Error(label)
    }
  }
  Timer {
    interval: 250
    running: true
    onTriggered: {
      const log = P.Snitch.history
      const prefs = P.Snitch.prefs
      const now = Math.floor(Date.now()/1000)
      const mode = Quickshell.env("HISTORY_TEST")
      if (mode === "write") {
        prefs.noticeInterval = 86400
        prefs.notifyFirstSeen = true
        prefs.notifyBursts = false
        prefs.notifyListed = false
        P.Snitch.monitor.toggleMute()
        const event = {kind:"listed", app:"private-app", name:"private.example"}
        log.record([event])
        test.check(!log.entries.length && !prefs.historyLog, "default off")
        prefs.historyMode = "session"
        log.showNames = true
        log.record([event])
        test.check(log.entries[0].detail.includes(event.name) && !prefs.historyLog, "session only")
        log.showNames = false
        test.check(!log.entries[0].detail, "forget details")
        prefs.historyMode = "week"
        log.showNames = true
        log.record(Array(130).fill(event))
        test.check(log.entries.length === 100 && JSON.parse(prefs.historyLog).length === 100, "bounded")
        test.check(!prefs.historyLog.includes("private"), "redacted storage")
        log.update([{at:now+50,kind:"ruleOn"}, {at:now,kind:"<b>"},
                    {at:now-604800,kind:"burst"}, {at:now-86400,kind:"filterOff"}], now)
        test.check(log.entries.length === 1, "bad or expired rows")
        prefs.historyMode = "day"
        test.check(!log.entries.length && !prefs.historyLog, "shorten retention")
        prefs.historyLog = "broken local settings"
        log.load()
        test.check(!log.entries.length && !prefs.historyLog, "recover malformed history")
        prefs.historyLog = JSON.stringify([{kind:"burst", at:now, detail:"private.example"}])
        log.load()
        test.check(!log.entries[0].detail && !prefs.historyLog.includes("private"), "reject stored labels")
        log.clear()
        log.confirmed("filter", null, true)
        log.confirmed("rule", {disabled:true,name:"private-app"}, false)
        log.record([event])
        test.check(log.entries[1].kind === "ruleOn" && log.entries[2].kind === "filterOff", "policy history")
      } else if (mode === "read") {
        test.check(P.Snitch.monitor.muted && prefs.noticeInterval === 86400 &&
                   prefs.notifyFirstSeen && !prefs.notifyBursts && !prefs.notifyListed, "notification settings restored")
        P.Snitch.monitor.toggleMute()
        P.Snitch.monitor.setNotifications(false)
        test.check(log.mode === "day" && log.entries.length === 3, "restored")
        test.check(!log.showNames && !log.entries[0].detail, "session detail reset")
        log.clear()
        test.check(!log.entries.length && !prefs.historyLog, "clear")
        log.record([{kind:"burst"}])
        prefs.historyMode = "session"
        test.check(!prefs.historyLog && log.entries.length === 1, "session removes saved copy")
        prefs.historyMode = "off"
        test.check(!log.entries.length && !prefs.historyLog, "off erases")
      } else {
        test.check(!P.Snitch.monitor.muted, "resume survives restart")
        test.check(!P.Snitch.monitor.notificationsEnabled && prefs.noticeInterval === 86400,
                   "desktop notifications stay off after restart")
        test.check(!log.recording && !log.entries.length && !prefs.historyLog, "erased after restart")
      }
      console.log("PASS history", mode)
      finish.start()
    }
  }
  Timer { id: finish; interval: 750; onTriggered: Qt.quit() }
}
