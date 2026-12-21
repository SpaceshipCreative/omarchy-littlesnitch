import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "plugin" as P

ShellRoot {
  id: root
  property int step: 0
  function check(ok, label) {
    if (!ok) {
      timer.stop()
      console.error("FAIL connections", label)
      Qt.quit()
      throw Error(label)
    }
  }
  function find(item, matches) {
    if (!item || !item.visible) return null
    if (matches(item)) return item
    for (const child of item.children || []) {
      const match = find(child, matches)
      if (match) return match
    }
    return null
  }
  function named(text) { return find(panel, item => item.text === text) }
  function click(text) {
    const button = find(panel, item => item.text === text && typeof item.clicked === "function")
    check(button && button.enabled, text)
    button.clicked()
  }
  function capture(name) {
    const dir = Quickshell.env("SNITCH_TEST_SHOTS")
    if (dir) frame.grabToImage(result => result.saveToFile(dir + "/" + name + ".png"))
  }
  FloatingWindow {
    implicitWidth: Style.space(418)
    implicitHeight: Style.space(780)
    Rectangle {
      id: frame
      width: parent.width
      height: panel.height + Style.space(32)
      color: Commons.Color.popups.background
      P.ControlCenter {
        id: panel
        x: Style.space(16)
        y: x
        width: Style.space(386)
        height: Math.min(implicitHeight, Style.space(650))
        snapshot: P.Snitch.feed.dataFrame
      }
    }
  }

  Timer {
    id: timer
    running: true
    repeat: true
    interval: 550
    onTriggered: {
      const n = ++root.step
      if (n === 1) {
        P.Snitch.bars = 1
        root.check(!P.Snitch.prefs.checkDestinations && !P.Snitch.prefs.useOllama, "opt-in only")
      } else if (n === 2) {
        root.capture("activity")
      } else if (n === 3) {
        root.click("Settings")
        root.click("1 day")
        root.check(P.Snitch.history.recording && P.Snitch.history.persistent, "history opt-in")
        P.Snitch.prefs.checkDestinations = true
        P.Snitch.prefs.useOllama = true
      } else if (n === 4) {
        root.check(root.find(panel, item => String(item.text).startsWith("Downloaded ")), "cache date")
        root.capture("settings")
        root.click("Test model")
      } else if (n === 5) {
        root.check(root.named("Local model found with tool support."), "model check")
        P.Snitch.prefs.modelName = "slow"
        root.click("Activity")
      } else if (n === 6) {
        root.click("View & block connections")
      } else if (n === 7) {
        root.check(root.named("Recent connections"), "recent apps")
        root.capture("connections")
      } else if (n === 8) {
        panel.contentY = 250
        const back = root.named("Back to Activity")
        root.check(back && back.mapToItem(panel, 0, 0).y < 10 && back.mapToItem(panel, 0, 0).y >= 0, "pinned Back")
        root.click("Back to Activity")
      } else if (n === 9) {
        root.check(!panel.connections && !panel.contentY && root.named("Most active apps"), "back to summary")
        root.click("View & block connections")
        root.named("Browser 1").parent.activated()
      } else if (n === 10) {
        root.check(root.named("Block this app…") && root.named("Review & block"), "action labels")
        root.check(root.find(panel, item => String(item.text).startsWith("HaGeZi flagged")), "row warning")
        root.capture("destinations")
      } else if (n === 11) {
        root.named("mail.example.org").parent.activated()
      } else if (n === 12) {
        root.check(root.named("Current policy · Allow by default"), "current decision")
        const rule = {id:4,remote:"example.net",scope:"hosts",direction:1,port:"443",protocol:2}
        root.check(panel.explain({kind:"rule",action:"deny",rule,related:true}).includes("rule #4"), "rule explanation")
        root.check(panel.explain({kind:"blocklist",action:"deny",value:"example.org",names:["Test"]}).includes("Test"), "blocklist explanation")
        root.check(root.named("Review this connection"), "inspector warning")
        P.Snitch.prefs.modelName = "fast"
      } else if (n === 13) {
        const note = root.named("AI suggests review · <b>Test</b> fast")
        root.check(note && note.textFormat === Text.PlainText, "model reply as plain text")
        root.capture("warning")
      } else if (n === 14) {
        root.check(!root.named("AI suggests review · <b>Test</b> slow"), "stale model reply")
        root.click("Block connection…")
      } else if (n === 15) {
        const form = root.find(panel, item => item.objectName === "quickBlock")
        root.check(form && form.draft().remote === "mail.example.org" && form.draft().name === "/usr/bin/browser", "rule preview")
        root.check(form.draft().duration === 0, "permanent default")
        root.check(form.draft().protocol === 31 && form.draft().port === "Any", "all traffic default")
        root.click("Use observed TCP port 443")
        root.check(form.draft().protocol === 2 && form.draft().port === "443", "observed scope")
        root.click("ICMP")
        root.check(form.draft().port === "Any", "no stale hidden port")
        root.click("Use observed TCP port 443")
        root.click("15 min")
        root.check(form.draft().duration === 900, "timed duration")
        root.click("Review rule")
      } else if (n === 16) {
        root.check(panel.confirmation?.item.until > Date.now()/1000 &&
                   root.find(panel, item => String(item.text).includes("Expires ")), "absolute deadline")
        root.check(root.find(panel, item => String(item.text).includes("TCP · 443")), "protocol review")
        root.capture("review")
        root.click("Cancel")
        root.click("Review rule")
      } else if (n === 17) {
        root.click("Block")
      } else if (n === 18) {
        root.check(panel.tab === 1 && root.named("Deny rule saved in Little Snitch."), "saved timed rule")
        root.check(root.find(panel, item => String(item.text).startsWith("Expires ")), "timed rule in list")
        root.click("Remove")
        root.click("Cancel")
        root.click("Activity")
      } else if (n === 19) {
        root.check(!panel.connections && !root.named("Review this connection"), "cleared selection and warning")
        const saved = P.Snitch.history.entries
        root.check(saved.length === 2 && saved[0]?.kind === "create" && saved[1]?.kind === "review",
                   "confirmed change and one warning per selection")
        root.check(!saved.some(e => e.detail || e.kind === "remove"), "redaction and no cancelled removal")
        root.click("Security history")
      } else if (n === 20) {
        root.check(root.named("Deny rule saved") && root.named("Connection flagged during review"), "history view")
        root.capture("history")
      } else if (n === 21) {
        root.click("Clear")
        root.check(P.Snitch.history.entries.length, "clear needs confirmation")
        root.click("Clear all?")
      } else if (n === 22) {
        root.check(root.named("No events recorded.") && !P.Snitch.prefs.historyLog, "cleared records")
        root.click("Activity")
        P.Snitch.prefs.checkDestinations = false
        P.Snitch.prefs.behavior = true
      } else if (n === 23) {
        P.Snitch.monitor.alerts = [{kind:"burst", app:"Browser", name:"new.example"}]
        root.capture("alert")
      } else if (n === 24) {
        root.click("Mute 8h")
        root.check(P.Snitch.monitor.muted && P.Snitch.monitor.alerts.length, "mute without dismissal")
        root.click("Dismiss")
        root.check(P.Snitch.monitor.muted && !P.Snitch.monitor.alerts.length, "dismiss keeps mute")
        root.click("Settings")
      } else if (n === 25) {
        root.check(root.named("Desktop notifications") && root.named("Resume"), "settings show mute")
        root.capture("notifications")
      } else if (n === 26) {
        root.click("Resume")
        root.check(!P.Snitch.monitor.muted && P.Snitch.monitor.noticeInterval === 14400, "resume preserves interval")
        root.named("Bursts of new destinations").parent.toggled()
        root.check(!P.Snitch.monitor.canNotify, "quiet with categories off")
        root.named("Individual new destinations").parent.toggled()
        root.check(P.Snitch.prefs.notifyFirstSeen && P.Snitch.monitor.canNotify, "individual opt-in")
        root.click("24 hours")
        root.check(P.Snitch.monitor.noticeInterval === 86400, "daily option")
        root.click("Mute 8h")
        const toggle = root.find(panel, item => item.objectName === "desktopNotifications")
        root.check(toggle?.checked && toggle.mapToItem(panel, 0, 0).y < 170, "master switch at top")
        toggle.toggled()
        root.check(!toggle.checked && !root.named("24 hours") && !root.named("Resume") &&
                   !P.Snitch.monitor.muted && !P.Snitch.monitor.canNotify && P.Snitch.monitor.behavior,
                   "turning off notifications keeps monitoring")
      } else if (n === 27) {
        root.capture("notifications-off")
      } else if (n === 28) {
        root.find(panel, item => item.objectName === "desktopNotifications").toggled()
        root.check(P.Snitch.monitor.canNotify && P.Snitch.monitor.noticeInterval === 86400 &&
                   !P.Snitch.prefs.notifyBursts && P.Snitch.prefs.notifyFirstSeen, "restore saved choices")
        root.click("15 min")
        root.check(P.Snitch.monitor.noticeInterval === 900 && P.Snitch.monitor.canNotify, "restore choices")
        P.Snitch.prefs.checkDestinations = true
        P.Snitch.prefs.background = true
        root.named("Threat list matches").parent.toggled()
        root.check(!P.Snitch.prefs.notifyListed, "list preference")
        console.log("PASS connections, pinned Back, list checks, review, cancellation, history and notification controls")
        Qt.quit()
      }
    }
  }
}
