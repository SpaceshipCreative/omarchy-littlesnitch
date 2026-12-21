import QtQuick
import QtQuick.Layouts
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Display.js" as Display

Item {
  id: panel
  required property var snapshot
  signal dismiss()
  property int tab: 0
  property var confirmation: null
  property var blockSource: null
  property string problem: ""
  property string notice: ""
  readonly property bool editing: !!blockSource
  readonly property bool browsing: !editing && !confirmation
  readonly property bool online: snapshot.status === "online"
  readonly property bool policyTab: tab === 1 || tab === 2
  readonly property var policies: policyFeed.dataFrame
  readonly property bool busy: !!(policyFeed.pending || Snitch.feed.pending)
  readonly property color ink: Commons.Color.popups.text
  readonly property color accent: Commons.Color.accent
  readonly property color danger: Commons.Color.urgent
  readonly property int gap: Style.space(10)
  readonly property string displayStatus: online ? strings.t(snapshot.disabled ? "off" : "on")
    : strings.t(snapshot.status || "offline")
  readonly property string viewStatus: online && (policyTab || editing) ? policies.status : snapshot.status
  readonly property bool connections: browsing && online && tab === 0 && activity.compact
  property alias contentY: scroll.contentY
  implicitHeight: scroll.y + body.implicitHeight
  onTabChanged: { confirmation = null; blockSource = null; notice = ""; activity.recent = false; contentY = 0 }
  onBlockSourceChanged: { problem = ""; notice = ""; contentY = 0 }
  onConfirmationChanged: contentY = 0
  onOnlineChanged: if (!online) { confirmation = null; blockSource = null }
  onSnapshotChanged: {
    if (confirmation && confirmation.kind === "filter" && snapshot.disabled === confirmation.disabled)
      confirmation = null
  }

  function launch() {
    panel.dismiss()
    Snitch.openMonitor()
  }

  function clockAt(seconds) {
    return Qt.locale(Commons.I18n.formatLocale).toString(new Date(seconds * 1000), "HH:mm:ss")
  }

  function processName(r) {
    let name = r.name || strings.t("anyProcess")
    return r.via ? strings.t("via").arg(name).arg(r.via) : name
  }

  function target(r) {
    const host = r.scope === "any" ? strings.t("anyServer") : r.scope === "localNet" ? strings.t("localNet")
      : r.scope === "domains" ? strings.t("domain").arg(r.remote) : r.remote || strings.t("unknown")
    const protocols = ["ICMP", "TCP", "UDP", "SCTP", "Other"].filter((_, i) => r.protocol & (1 << i))
    const port = r.port === "Any" ? "" : r.port
    return [r.direction === 1 ? "↑" : r.direction === 2 ? "↓" : "↕", host,
      r.protocol === 31 ? "" : protocols.join("/"), port].filter(Boolean).join(" ")
  }

  function ask(kind, item) {
    const disabling = !item.disabled
    const title = (disabling ? "disable" : "enable") + (kind === "rule" ? "Rule" : "List")
    confirmation = {kind, item, disabled: disabling, title}
  }

  function explain(decision) {
    if (snapshot.disabled) return strings.t("policyOff")
    if (!decision) return strings.t("policyUnknown")
    const action = strings.t(decision.action)
    let reason
    if (decision.kind === "rule") {
      const rule = decision.rule
      reason = strings.t("policyRule").arg(action).arg(rule.id)
        + "\n" + processName(rule) + " · " + target(rule)
    } else if (decision.kind === "blocklist") {
      reason = strings.t("policyBlocklist").arg(decision.value)
      if (decision.names.length) reason += "\n" + decision.names.join(", ")
    } else {
      reason = strings.t("policyDefault").arg(action)
    }
    return decision.related ? reason + "\n" + strings.t("policyExceptions") : reason
  }

  function startBlock(source) {
    if (!busy && online) blockSource = source || ({})
  }

  function ruleSummary(rule) {
    const destination = rule.scope === "any" ? strings.t("anyServer")
      : strings.t(rule.scope === "domains" ? "domainTree" : rule.scope === "hosts" ? "hostOnly" : "ipOnly").arg(rule.remote)
    return [processName(rule), destination, strings.t(["", "outgoing", "incoming", "both"][rule.direction]),
      rule.protocol === 31 ? strings.t("allTraffic")
        : [1,16].includes(rule.protocol) ? strings.t("protocol" + rule.protocol)
        : strings.t("protocolScope").arg(strings.t("protocol" + rule.protocol))
          .arg(rule.port === "Any" ? strings.t("allPorts") : rule.port),
      lifetime(rule)].join("\n")
  }

  function lifetime(rule) {
    if (!rule.until) return strings.t("permanent")
    const time = Qt.locale(Commons.I18n.formatLocale).toString(new Date(rule.until * 1000), "yyyy-MM-dd HH:mm:ss")
    if (expired(rule)) return strings.t("expiredAt").arg(time)
    if (rule.duration) return strings.t("timedUntil").arg(strings.t("duration" + rule.duration)).arg(time)
    return strings.t("until").arg(time)
  }

  function expired(rule) {
    return !!rule?.until && rule.until <= (panel.snapshot.end || Math.floor(Date.now() / 1000) - 1) + 1
  }

  function submit() {
    const c = confirmation
    if (!c || busy || !online) return
    if (c.kind === "create" && expired(c.item)) return
    confirmation = null
    if (c.kind === "create") {
      policyFeed.change({kind: c.kind, item: c.item, before: panel.policies.rules.map(r => r.id)})
    } else if (c.kind === "filter") Snitch.feed.change({kind: "filter", disabled: c.disabled})
    else policyFeed.change({kind: c.kind, item: c.item})
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  Flickable {
    id: scroll
    y: navigation.visible ? navigation.height + panel.gap : 0
    width: parent.width
    height: Math.max(0, parent.height - y)
    contentHeight: body.implicitHeight
    contentWidth: width
    boundsBehavior: Flickable.StopAtBounds
    clip: true
    WheelScroll { flickable: scroll }
  }
  LocalFeed {
    transport: Snitch
    id: policyFeed
    // Read tab directly. Closing the editor during a successful create must
    // keep this subscription alive until the new rule is visible.
    wanted: panel.online && (panel.tab === 1 || panel.tab === 2 || panel.editing || !!pending)
    mode: "policies"
    onReviewed: result => {
      if (!panel.editing) return
      if (result.error) panel.problem = result.error
      else if (result.item) panel.confirmation = {kind: "create", title: "confirmBlock", item: result.item}
    }
    onApplied: (kind, item, disabled) => {
      Snitch.history.confirmed(kind, item, disabled)
      if (kind === "create" || kind === "remove") {
        panel.tab = 1
        panel.blockSource = null
        panel.notice = kind === "create" ? "added" : "removed"
        panel.contentY = 0
      }
    }
    onDataFrameChanged: if (dataFrame.status !== "online" && panel.confirmation?.kind !== "filter") panel.confirmation = null
  }
  LocalFeed {
    transport: Snitch
    id: details
    wanted: panel.online && panel.tab === 0
    mode: "focus"
  }

  component Action: Button {
    fontSize: Style.font.body
    foreground: panel.ink
    horizontalPadding: Style.space(7)
    verticalPadding: Style.space(6)
    opacity: enabled ? 1 : 0.55
  }
  component BackButton: Action {
    iconText: Commons.I18n.rightToLeft ? "→" : "←"
    bordered: true
    focusable: true
  }
  component MuteButton: Action {
    visible: Snitch.monitor.canNotify || Snitch.monitor.muted
    text: Display.safe(strings.t(Snitch.monitor.muted ? "resumeNotices" : "muteNotices"))
    focusable: true
    onClicked: Snitch.monitor.toggleMute()
  }
  component ConnectionRow: RowLayout {
    id: row
    signal activated()
    readonly property bool highlighted: hover.hovered || activeFocus
    Accessible.role: Accessible.Button
    Accessible.onPressAction: row.activated()
    activeFocusOnTab: true
    Keys.onReturnPressed: activated()
    Keys.onEnterPressed: activated()
    Keys.onSpacePressed: activated()
    onActiveFocusChanged: {
      if (!activeFocus) return
      const top = mapToItem(scroll.contentItem, 0, 0).y
      if (top < scroll.contentY) scroll.contentY = top
      else if (top + height > scroll.contentY + scroll.height)
        scroll.contentY = top + height - scroll.height
    }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: row.activated() }
  }
  component Heading: Plain {
    font.bold: true
    font.pixelSize: Style.font.subtitle
  }
  component Note: Plain {
    width: parent.width
    wrapMode: Text.Wrap
    opacity: 0.78
    font.pixelSize: Style.font.bodySmall
  }
  component Option: RowLayout {
    id: opt
    required property string title
    required property bool checked
    signal toggled()
    width: parent.width
    Plain { text: opt.title; Layout.fillWidth: true }
    ToggleSwitch { checked: opt.checked; trackHeight: Style.space(16); onToggled: opt.toggled() }
  }
  component Metric: Column {
    required property string title
    required property string value
    required property color tint
    spacing: Style.space(3)
    Plain { text: parent.title; opacity: 0.8; font.pixelSize: Style.font.bodySmall }
    Plain {
      text: parent.value
      color: parent.tint
      font.pixelSize: Style.font.heading
      font.bold: true
    }
  }

  // Stay reachable even when the list of recent apps fills the popup.
  RowLayout {
    id: navigation
    width: panel.width
    visible: panel.connections
    spacing: panel.gap
    BackButton {
      Layout.fillWidth: true
      text: Display.safe(strings.t("backActivity"))
      foreground: panel.accent
      onClicked: {
        activity.recent = false
        activity.selectApp(null)
      }
    }
    Action {
      text: Display.safe(strings.t("quickBlock"))
      bordered: true
      onClicked: panel.startBlock()
    }
  }

  Column {
    id: body
    parent: scroll.contentItem
    width: panel.width
    spacing: panel.gap

    RowLayout {
      width: parent.width
      visible: !panel.connections
      spacing: panel.gap
      Plain {
        text: panel.online ? (panel.snapshot.disabled ? "󰀪" : "󰳈") : "󰦜"
        font.pixelSize: Style.font.display
        color: panel.online && !panel.snapshot.disabled ? panel.accent : panel.danger
      }
      Column {
        Layout.fillWidth: true
        spacing: Style.space(2)
        Plain { text: "Little Snitch"; font.pixelSize: Style.font.heading; font.bold: true }
        Plain {
          width: parent.width
          text: panel.displayStatus
          color: panel.online && panel.snapshot.disabled ? panel.danger : panel.ink
          font.pixelSize: Style.font.bodySmall
        }
      }
      ToggleSwitch {
        visible: panel.online
        checked: panel.online && !panel.snapshot.disabled
        busy: panel.busy || !panel.browsing
        onToggled: panel.confirmation = { kind: "filter", disabled: checked,
          title: checked ? "disableFilter" : "enableFilter" }
      }
    }

    RowLayout {
      width: parent.width
      visible: panel.browsing && !panel.connections
      enabled: !panel.busy
      spacing: Style.space(2)
      Repeater {
        model: ["activity", "rules", "lists", "settings"]
        Action {
          required property int index
          required property string modelData
          Layout.fillWidth: true
          Layout.preferredWidth: index === 2 ? 106 : index === 1 ? 66 : 84
          text: Display.safe(strings.t(modelData))
          selected: panel.tab === index
          onClicked: panel.tab = index
        }
      }
    }

    PanelSeparator { visible: !panel.connections }
    Note {
      visible: panel.connections && panel.snapshot.disabled === true
      text: strings.t("off")
      color: panel.danger
    }
    Note {
      visible: !!panel.notice && panel.browsing && !panel.busy
      text: panel.notice ? strings.t(panel.notice) : ""
      color: panel.accent
    }
    Loader {
      width: parent.width
      active: panel.editing
      visible: active && !panel.confirmation && panel.viewStatus === "online"
      sourceComponent: QuickBlock {
        objectName: "quickBlock"
        source: panel.blockSource
        busy: panel.busy
        enabled: !panel.busy
        problem: panel.problem
        onCancel: panel.blockSource = null
        onReview: draft => {
          panel.problem = ""
          policyFeed.change({kind: "preview", item: draft})
        }
      }
    }
    Note {
      visible: panel.busy || Snitch.feed.failed || policyFeed.failed
      text: strings.t(panel.busy ? "pending" : "failed")
      color: panel.busy ? panel.ink : panel.danger
    }

    Column {
      id: prompt
      width: parent.width
      visible: !!panel.confirmation
      spacing: panel.gap
      readonly property var change: panel.confirmation
      Heading {
        text: prompt.change ? strings.t(prompt.change.title) : ""
        width: parent.width
        wrapMode: Text.Wrap
      }
      Plain {
        width: parent.width
        wrapMode: Text.Wrap
        text: {
          const c = prompt.change
          if (!c) return ""
          if (c.kind === "filter") return strings.t(c.disabled ? "disableInfo" : "enableInfo")
          if (c.kind === "list") return c.item.name
          if (c.kind === "create" || c.kind === "remove") return panel.ruleSummary(c.item)
          return strings.t(c.item.action) + " · " + panel.processName(c.item) + "\n" + panel.target(c.item)
        }
      }
      Note {
        visible: prompt.change?.kind === "create" && panel.snapshot.disabled === true
        text: strings.t("filterOffRule")
        color: panel.danger
      }
      RowLayout {
        width: parent.width
        Action {
          Layout.fillWidth: true
          text: Display.safe(strings.t("cancel"))
          bordered: true
          onClicked: panel.confirmation = null
        }
        Action {
          Layout.fillWidth: true
          text: Display.safe(strings.t(prompt.change?.kind === "create" ? "block"
            : prompt.change?.kind === "remove" ? "remove" : prompt.change?.disabled ? "disable" : "enable"))
          foreground: panel.danger
          bordered: true
          enabled: panel.online && !panel.busy && (prompt.change?.kind === "filter" || panel.policies.status === "online")
            && (prompt.change?.kind !== "create" || !panel.expired(prompt.change.item))
          onClicked: panel.submit()
        }
      }
    }

    Column {
      visible: !panel.confirmation && panel.tab < 3 && panel.viewStatus !== "online"
      width: parent.width
      spacing: panel.gap
      Note {
        text: strings.t(panel.viewStatus === "restricted" ? "restrictedHelp"
          : panel.viewStatus === "offline" ? "offlineHelp" : "connecting")
      }
      Action {
        visible: panel.editing
        width: parent.width
        text: Display.safe(strings.t("cancel"))
        onClicked: panel.blockSource = null
      }
      Action {
        visible: panel.viewStatus !== "connecting"
        width: parent.width
        text: Display.safe(strings.t("retry"))
        onClicked: (panel.online ? policyFeed : Snitch.feed).refresh()
      }
    }

    Column {
      id: activity
      width: parent.width
      visible: panel.browsing && panel.online && panel.tab === 0
      spacing: panel.gap
      readonly property var dataSet: panel.snapshot
      property bool recent: false
      readonly property bool selection: !!interval.selected
      readonly property bool compact: recent || selection
      readonly property var inspection: interval.inspector
      readonly property var interval: details.dataFrame
      readonly property var apps: (recent ? interval.recent : interval.apps) || []
      readonly property var denials: interval.denied || []
      readonly property var hosts: interval.hosts || []
      readonly property bool checks: visible && selection && Snitch.prefs.checkDestinations
      readonly property var focusSample: plot.cursor >= 0 ? plot.samples[plot.cursor] : null
      // Chart columns are fixed five-second spans; the newest is still filling.
      readonly property int focusStart: focusSample ? (Math.floor(dataSet.end / 5) - 59 + plot.cursor) * 5 : 0
      readonly property int focusEnd: focusSample ? Math.min(focusStart + 4, dataSet.end) : 0
      onFocusEndChanged: if (details.wanted) focusDelay.restart()
      function selectApp(app) {
        panel.contentY = 0
        details.send({kind: "app", id: app ? app.id : null})
      }
      Timer {
        id: focusDelay
        interval: 140
        onTriggered: details.send({kind: "focus", start: activity.focusStart, end: activity.focusEnd})
      }
      ProfileTask {
        id: rowCheck
        request: {
          if (!activity.checks || !activity.hosts.length) return null
          const names = activity.hosts.map(h => h.indicator).filter(Boolean).sort()
          return names.length ? {action: "rows", names} : null
        }
      }

      Column {
        visible: !activity.compact && Snitch.monitor.alerts.length > 0
        width: parent.width
        spacing: Style.space(4)
        RowLayout {
          width: parent.width
          Heading { Layout.fillWidth: true; text: strings.t("checkTitle"); color: panel.danger }
          MuteButton {}
          Action {
            text: Display.safe(strings.t("dismissAlerts"))
            onClicked: Snitch.monitor.alerts = []
          }
        }
        Repeater {
          model: Snitch.monitor.alerts.slice(0, 3)
          Note {
            required property var modelData
            text: strings.t(modelData.kind).arg(modelData.app).arg(modelData.name)
          }
        }
      }

      Row {
        visible: !activity.compact
        width: parent.width
        Metric {
          width: parent.width / 2
          title: "↓  " + strings.t("download")
          tint: panel.accent
          value: activity.focusSample ? Snitch.amount(activity.focusSample[0], false)
            : Snitch.amount(activity.dataSet.rx, true)
        }
        Metric {
          width: parent.width / 2
          title: "↑  " + strings.t("upload")
          tint: panel.ink
          value: activity.focusSample ? Snitch.amount(activity.focusSample[1], false)
            : Snitch.amount(activity.dataSet.tx, true)
        }
      }

      TrafficChart {
        id: plot
        visible: !activity.compact
        width: parent.width
        height: Style.space(86)
        samples: activity.dataSet.chart || []
        cursor: pointer.containsMouse && samples.length ? Math.max(0, Math.min(samples.length - 1,
          Math.floor((mirrored ? width - pointer.mouseX : pointer.mouseX) / width * samples.length))) : -1
        MouseArea {
          id: pointer
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: panel.launch()
        }
      }

      RowLayout {
        width: parent.width
        visible: !activity.compact
        Plain {
          font.pixelSize: Style.font.bodySmall
          opacity: 0.78
          Layout.fillWidth: true
          text: !activity.dataSet.ready ? strings.t("unavailable")
            : activity.focusSample ? panel.clockAt(activity.focusStart)
              + " – " + panel.clockAt(activity.focusEnd) : strings.t("window")
        }
        Plain {
          font.pixelSize: Style.font.bodySmall
          opacity: 0.78
          text: activity.focusSample ? "× " + Commons.I18n.formatNumber(activity.focusSample[2]) : strings.t("now")
        }
      }

      PanelSeparator { visible: !activity.compact }
      RowLayout {
        visible: activity.selection
        width: parent.width
        Heading { Layout.fillWidth: true; text: activity.interval.current || strings.t("expired"); elide: Text.ElideMiddle }
        BackButton {
          visible: activity.recent || activity.interval.depth > 1
          text: Display.safe(strings.t(activity.interval.depth === 1 ? "allApps" : "back"))
          onClicked: { details.send({kind: "back"}); panel.contentY = 0 }
        }
      }
      Note {
        visible: activity.selection && !!activity.inspection
        text: activity.inspection ? [activity.inspection.validApp ? panel.processName(activity.inspection) : strings.t("unknownApp"),
          activity.inspection.dns, activity.inspection.ip,
          activity.inspection.direction ? strings.t(activity.inspection.direction === 1 ? "outgoing" : "incoming") : ""]
          .filter(v => v && v !== activity.interval.current).join("\n") : ""
      }
      Note {
        visible: activity.selection && !!activity.inspection
        opacity: 1
        text: panel.explain(activity.inspection?.decision)
      }
      ConnectionReview {
        width: parent.width
        peer: activity.checks && activity.interval.depth > 1 && (activity.inspection?.dns || activity.inspection?.ip)
          ? activity.inspection : null
      }
      Action {
        width: parent.width
        visible: activity.selection
        focusable: true
        enabled: !!activity.inspection && (activity.interval.depth > 1 || activity.inspection.validApp)
        text: Display.safe(strings.t(activity.interval.depth === 1 ? "blockApp" : "blockConnection"))
        foreground: panel.danger
        bordered: true
        onClicked: panel.startBlock(Object.assign({},activity.inspection,{wholeApp:activity.interval.depth === 1}))
      }
      RowLayout {
        visible: !activity.compact
        width: parent.width
        Action {
          Layout.fillWidth: true
          text: Display.safe(strings.t("connections"))
          foreground: panel.accent
          focusable: true
          bordered: true
          onClicked: { activity.recent = true; panel.contentY = 0 }
        }
        Action {
          text: Display.safe(strings.t("quickBlock"))
          bordered: true
          onClicked: panel.startBlock()
        }
      }
      Heading {
        visible: !activity.selection || !!activity.hosts.length
        text: strings.t(activity.selection ? "hosts" : activity.recent ? "recent" : "apps")
      }
      Note { visible: activity.recent && !activity.selection; text: strings.t("recentHint") }
      Note {
        visible: !!rowCheck.result.matches?.length
        text: strings.t("listWarning")
        color: panel.danger
      }
      Note {
        visible: activity.checks && activity.interval.depth === 1
          && (rowCheck.result.error || rowCheck.result.state === "missing" || rowCheck.result.state === "expired")
        text: strings.t(rowCheck.result.error ? "checkError" : rowCheck.result.state === "expired" ? "expiredLists" : "missingLists")
      }
      Note {
        visible: activity.selection ? !activity.hosts.length && activity.interval.depth === 1 : !activity.apps.length
        text: activity.interval.status !== "online" ? strings.t(activity.interval.status || "connecting")
          : strings.t(activity.selection ? "none" : "noApps")
      }
      Repeater {
        model: activity.hosts
        ConnectionRow {
          id: host
          required property var modelData
          width: activity.width
          Accessible.name: strings.t("reviewDestination").arg(modelData.name)
          onActivated: {
            details.send({kind: "drill", id: modelData.id})
            panel.contentY = 0
          }
          Plain {
            visible: !!rowCheck.result.matches?.includes(host.modelData.indicator)
            text: "󰀪"
            color: panel.danger
          }
          Plain { text: "󰅙"; color: panel.danger; visible: host.modelData.at > 0 }
          Plain { text: host.modelData.name; elide: Text.ElideMiddle; Layout.fillWidth: true; color: host.highlighted ? panel.accent : panel.ink }
          Plain { text: host.modelData.last ? panel.clockAt(host.modelData.last) : Snitch.amount(host.modelData.total, false) }
          Plain {
            text: strings.t("reviewBlock")
            color: panel.accent
            font.pixelSize: Style.font.bodySmall
            font.underline: host.highlighted
          }
          Plain { text: Commons.I18n.rightToLeft ? "‹" : "›"; color: panel.accent }
        }
      }
      Repeater {
        model: activity.selection ? [] : activity.apps
        ConnectionRow {
          id: app
          required property var modelData
          width: activity.width
          spacing: panel.gap
          Accessible.name: modelData.name
          onActivated: activity.selectApp(modelData)
          Plain {
            Layout.fillWidth: true
            text: app.modelData.name
            color: app.highlighted ? panel.accent : panel.ink
            font.underline: app.highlighted
            elide: Text.ElideMiddle
          }
          Rectangle {
            visible: !activity.recent
            Layout.preferredWidth: activity.width * 0.24
            height: Style.space(5)
            radius: height / 2
            color: Qt.alpha(panel.ink, 0.12)
            Rectangle {
              anchors.left: parent.left
              height: parent.height
              width: parent.width * app.modelData.total / Math.max(1, activity.apps[0]?.total || 1)
              radius: height / 2
              color: panel.accent
            }
          }
          Plain {
            text: activity.recent && app.modelData.last ? panel.clockAt(app.modelData.last) : Snitch.amount(app.modelData.total, false)
            Layout.preferredWidth: Style.space(68)
            horizontalAlignment: Text.AlignRight
          }
          Plain { visible: activity.recent; text: Commons.I18n.rightToLeft ? "‹" : "›"; color: panel.accent }
        }
      }

      Action {
        visible: !activity.compact && Snitch.history.recording
        width: parent.width
        text: Display.safe(strings.t("history"))
        bordered: true
        onClicked: panel.tab = 4
      }
      PanelSeparator { visible: !activity.compact }
      RowLayout {
        visible: !activity.compact
        width: parent.width
        Heading { text: strings.t("denied"); Layout.fillWidth: true }
        Heading {
          color: activity.interval.blocked ? panel.danger : panel.ink
          text: Commons.I18n.formatNumber(activity.interval.blocked || 0)
        }
      }
      Note {
        visible: !activity.compact && !activity.denials.length && activity.interval.status === "online"
        text: strings.t(activity.interval.blocked ? "noDetails" : "noBlocks")
      }
      Repeater {
        model: activity.compact ? [] : activity.denials
        RowLayout {
          id: denial
          required property var modelData
          width: activity.width
          HoverHandler { id: denyHover; cursorShape: Qt.PointingHandCursor }
          TapHandler { onTapped: activity.selectApp(denial.modelData) }
          Plain { text: "󰅙"; color: panel.danger }
          Plain {
            text: denial.modelData.name
            Layout.fillWidth: true
            elide: Text.ElideMiddle
            color: denyHover.hovered ? panel.accent : panel.ink
            font.underline: denyHover.hovered
          }
          Plain { text: panel.clockAt(denial.modelData.at); opacity: 0.8 }
        }
      }
    }

    Column {
      id: policy
      visible: panel.browsing && panel.online && panel.policyTab && panel.policies.status === "online"
      width: parent.width
      spacing: panel.gap
      readonly property bool rules: panel.tab === 1
      readonly property var entries: (rules ? panel.policies.rules : panel.policies.lists) || []
      Action {
        width: parent.width
        visible: policy.rules
        text: Display.safe(strings.t("quickBlock"))
        bordered: true
        onClicked: panel.startBlock()
      }
      Heading {
        text: strings.t(policy.rules ? "rules" : "lists") + "  ·  " + Commons.I18n.formatNumber(policy.entries.length)
      }
      Note { visible: !policy.entries.length; text: strings.t(policy.rules ? "noRules" : "noLists") }
      Repeater {
        model: policy.entries
        RowLayout {
          id: entry
          width: policy.width
          required property var modelData
          readonly property bool rule: !!modelData.action
          Column {
            Layout.fillWidth: true
            spacing: Style.space(3)
            Plain {
              width: parent.width
              text: entry.rule ? strings.t(entry.modelData.action) + " · " + panel.processName(entry.modelData)
                : entry.modelData.name
              elide: Text.ElideMiddle
              opacity: entry.modelData.disabled ? 0.6 : 1
            }
            Note { visible: entry.rule; text: entry.rule ? panel.target(entry.modelData) : "" }
            Note { visible: !!entry.modelData.until; text: panel.lifetime(entry.modelData) }
            Note { visible: entry.modelData.id < 1; text: strings.t("factory") }
          }
          Action {
            visible: entry.modelData.quick === true && !panel.policies.truncated
            enabled: !panel.busy
            text: Display.safe(strings.t("remove"))
            foreground: panel.danger
            onClicked: panel.confirmation = {kind:"remove", title:"confirmRemove", item:entry.modelData}
          }
          ToggleSwitch {
            trackHeight: Style.space(16)
            checked: !entry.modelData.disabled
            busy: panel.busy
            interactive: entry.modelData.id > 0 && !panel.expired(entry.modelData)
            opacity: interactive ? 1 : 0.5
            onToggled: panel.ask(entry.rule ? "rule" : "list", entry.modelData)
          }
        }
      }
      Note {
        text: strings.t((policy.rules ? panel.policies.truncated : panel.policies.listsTruncated) ? "truncated"
          : policy.rules ? "editor" : "subscriptions")
      }
    }

    Column {
      visible: panel.browsing && panel.tab === 3
      width: parent.width
      spacing: panel.gap
      RowLayout {
        width: parent.width
        Heading { Layout.fillWidth: true; text: strings.t("notifications") }
        Plain { text: strings.t(noticeSwitch.checked ? "noticesOn" : "noticesOff") }
        ToggleSwitch {
          id: noticeSwitch
          objectName: "desktopNotifications"
          checked: Snitch.monitor.notificationsEnabled
          trackHeight: Style.space(18)
          activeFocusOnTab: true
          hasCursor: activeFocus
          Accessible.role: Accessible.CheckBox
          Accessible.name: strings.t("notifications")
          Accessible.checked: checked
          Accessible.onPressAction: toggled()
          Keys.onSpacePressed: toggled()
          onToggled: Snitch.monitor.setNotifications(!checked)
        }
      }
      Note {
        visible: !noticeSwitch.checked
        text: strings.t("noticesDisabled")
      }
      Column {
        width: parent.width
        visible: noticeSwitch.checked
        spacing: panel.gap
        RowLayout {
          width: parent.width
          Plain { Layout.fillWidth: true; text: strings.t("noticeHelp") }
          MuteButton {}
        }
        RowLayout {
          width: parent.width
          Repeater {
            model: Snitch.monitor.intervals
            Action {
              required property int modelData
              Layout.fillWidth: true
              Layout.preferredWidth: 1
              selected: Snitch.monitor.noticeInterval === modelData
              text: Display.safe(strings.t(modelData === 86400 ? "noticeDay" : "duration" + modelData))
              onClicked: Snitch.prefs.noticeInterval = modelData
            }
          }
        }
        Note {
          visible: Snitch.monitor.muted
          text: strings.t("mutedUntil").arg(panel.clockAt(Snitch.prefs.muteUntil))
        }
        readonly property bool lists: Snitch.prefs.checkDestinations && Snitch.prefs.background
        Note {
          visible: !parent.lists && !Snitch.prefs.behavior
          text: strings.t("noticeSources")
        }
        Option {
          visible: parent.lists
          title: strings.t("notifyListed")
          checked: Snitch.prefs.notifyListed
          onToggled: Snitch.prefs.notifyListed = !checked
        }
        Option {
          visible: Snitch.prefs.behavior
          title: strings.t("notifyBursts")
          checked: Snitch.prefs.notifyBursts
          onToggled: Snitch.prefs.notifyBursts = !checked
        }
        Option {
          visible: Snitch.prefs.behavior
          title: strings.t("notifyFirstSeen")
          checked: Snitch.prefs.notifyFirstSeen
          onToggled: Snitch.prefs.notifyFirstSeen = !checked
        }
      }
      PanelSeparator {}
      Heading { text: strings.t("checkTitle") }
      Option {
        title: strings.t("checkDestinations")
        checked: Snitch.prefs.checkDestinations
        onToggled: Snitch.prefs.checkDestinations = !checked
      }
      Note { text: strings.t("checkHelp") }
      Option {
        title: strings.t("behavior")
        checked: Snitch.prefs.behavior
        onToggled: Snitch.prefs.behavior = !checked
      }
      Note {
        visible: Snitch.prefs.behavior
        text: strings.t(!Snitch.monitor.online ? "watchPaused" : Snitch.monitor.learning ? "learning" : "behaviorHelp")
      }
      Action {
        visible: Snitch.monitor.behavior
        width: parent.width
        text: Display.safe(strings.t("resetBaseline"))
        bordered: true
        onClicked: Snitch.monitor.resetBaseline()
      }
      Column {
        width: parent.width
        visible: Snitch.prefs.checkDestinations
        spacing: panel.gap
        onVisibleChanged: {
          if (visible && !feeds.busy) feeds.run({action: "status"})
          if (!Snitch.prefs.checkDestinations) feeds.request = null
        }
        ProfileTask { id: feeds }
        Option {
          title: strings.t("background")
          checked: Snitch.prefs.background
          onToggled: Snitch.prefs.background = !checked
        }
        Note {
          visible: Snitch.prefs.background
          text: strings.t(Snitch.monitor.status)
        }
        Note { text: strings.t("listHelp") }
        Action {
          width: parent.width
          enabled: !feeds.busy
          bordered: true
          focusable: true
          text: Display.safe(strings.t(feeds.busy && feeds.request?.action === "refresh" ? "downloading" : "updateLists"))
          onClicked: feeds.run({action: "refresh"})
        }
        Note {
          visible: !feeds.busy
          text: feeds.result.error ? strings.t("downloadError")
            : feeds.result.state === "ready" ? strings.t("updated").arg(Qt.locale(Commons.I18n.formatLocale)
              .toString(new Date(feeds.result.stamp * 1000), Locale.ShortFormat))
            : strings.t(feeds.result.state === "expired" ? "expiredLists" : "notDownloaded")
        }
        Option {
          title: strings.t("useOllama")
          checked: Snitch.prefs.useOllama
          onToggled: Snitch.prefs.useOllama = !checked
        }
        Column {
          width: parent.width
          visible: Snitch.prefs.useOllama
          spacing: panel.gap
          onVisibleChanged: if (!visible) modelTest.request = null
          ProfileTask { id: modelTest }
          Note { text: strings.t("modelHelp") }
          RowLayout {
            width: parent.width
            TextField {
              id: modelInput
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              foreground: panel.ink
              maximumLength: 95
              placeholderText: strings.t("modelPlaceholder")
              text: Snitch.prefs.modelName
              onTextEdited: {
                modelTest.request = null
                Snitch.prefs.modelName = text.trim()
              }
            }
            Action {
              text: Display.safe(strings.t(modelTest.busy ? "checking" : "testModel"))
              enabled: !!modelInput.text.trim() && !modelTest.busy
              bordered: true
              focusable: true
              onClicked: modelTest.run({action: "test", model: modelInput.text.trim()})
            }
          }
          Note {
            visible: !!modelTest.request && !modelTest.busy
            text: strings.t(modelTest.result.connected ? "modelConnected" : "modelFailure")
          }
        }
      }
      PanelSeparator {}
      Heading { text: strings.t("history") }
      RowLayout {
        width: parent.width
        Repeater {
          model: ["off", "session", "day", "week"]
          Action {
            required property string modelData
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            selected: Snitch.history.mode === modelData
            text: Display.safe(strings.t("retention_" + modelData))
            onClicked: Snitch.prefs.historyMode = modelData
          }
        }
      }
      Note { text: strings.t("historyHelp") }
      Option {
        visible: Snitch.history.recording
        title: strings.t("historyDetails")
        checked: Snitch.history.showNames
        onToggled: Snitch.history.showNames = !checked
      }
      Action {
        visible: Snitch.history.recording
        width: parent.width
        text: Display.safe(strings.t("historyOpen"))
        bordered: true
        onClicked: panel.tab = 4
      }
      PanelSeparator {}
      Heading { text: strings.t("bar") }
      RowLayout {
        width: parent.width
        Repeater {
          model: ["chart", "meter", "icon"]
          Action {
            required property string modelData
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            text: Display.safe(strings.t(modelData))
            selected: Snitch.prefs.display === modelData
            onClicked: Snitch.prefs.display = modelData
          }
        }
      }
      Option { title: strings.t("rates"); checked: Snitch.prefs.rates; onToggled: Snitch.prefs.rates = !checked }
      Option { title: strings.t("flash"); checked: Snitch.prefs.flash; onToggled: Snitch.prefs.flash = !checked }
      Option { title: strings.t("live"); checked: Snitch.prefs.live; onToggled: Snitch.prefs.live = !checked }
      Note { text: strings.t("help") }
      Note { text: strings.t("scope") }
      Note { text: strings.t("shortcut") }
    }

    Column {
      id: historyView
      visible: panel.browsing && panel.tab === 4
      width: parent.width
      spacing: panel.gap
      property bool clearing: false
      onVisibleChanged: clearing = false
      RowLayout {
        width: parent.width
        Heading { Layout.fillWidth: true; text: strings.t("history") }
        Action {
          visible: !!Snitch.history.entries.length
          foreground: panel.danger
          text: Display.safe(strings.t(historyView.clearing ? "historyConfirm" : "historyClear"))
          onClicked: {
            if (historyView.clearing) Snitch.history.clear()
            historyView.clearing = !historyView.clearing && !!Snitch.history.entries.length
          }
        }
      }
      Note { visible: !Snitch.history.entries.length; text: strings.t("historyEmpty") }
      Repeater {
        model: historyView.visible ? Snitch.history.entries : []
        Column {
          width: historyView.width
          required property var modelData
          Plain {
            width: parent.width
            wrapMode: Text.Wrap
            text: strings.t("event_" + parent.modelData.kind)
          }
          Note {
            text: [Qt.locale(Commons.I18n.formatLocale).toString(new Date(parent.modelData.at * 1000),
              Locale.ShortFormat), parent.modelData.detail].filter(Boolean).join(" · ")
          }
        }
      }
    }
    PanelSeparator {}
    Action {
      width: parent.width
      iconText: "󰏌"
      text: Display.safe(strings.t("open"))
      bordered: true
      onClicked: panel.launch()
    }
  }
}
