import QtQuick
import qs.Commons
import qs.Commons as Commons

Column {
  id: review
  required property var peer
  readonly property var facts: check.result.facts
  readonly property bool domainHit: facts?.domain === "listed"
  readonly property bool ipHit: facts?.ip === "listed"
  readonly property bool mixed: !!facts?.recently_allowed && !!facts.recently_blocked
  readonly property bool warning: domainHit || ipHit || mixed
  readonly property string selection: peer ? JSON.stringify([peer.row, peer.name, peer.dns, peer.ip, peer.direction]) : ""
  property bool recorded: false
  onSelectionChanged: recorded = false
  visible: !!peer
  spacing: Style.space(4)

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  ProfileTask {
    id: check
    onResultChanged: {
      if (result.facts && !review.recorded && review.peer && (result.facts.domain === "listed"
          || result.facts.ip === "listed" || result.facts.recently_allowed && result.facts.recently_blocked
          || result.review === true)) {
        review.recorded = true
        Snitch.history.record([{kind:"review",app:review.peer.name,name:review.peer.dns || review.peer.ip}])
      }
    }
    request: review.peer ? {
      action: "inspect", row: review.peer.row, dns: review.peer.dns, ip: review.peer.ip,
      direction: review.peer.direction, blocked: review.peer.blocked, allowed: review.peer.allowed,
      model: Snitch.prefs.useOllama ? Snitch.prefs.modelName : null
    } : null
  }

  component Detail: Plain {
    width: parent.width
    wrapMode: Text.Wrap
    font.pixelSize: Style.font.bodySmall
  }

  Plain {
    width: parent.width
    font.bold: true
    color: review.warning ? Commons.Color.urgent : Commons.Color.popups.text
    text: strings.t(review.warning ? "reviewWarning" : "checkTitle")
  }
  Detail {
    visible: !review.facts
    text: strings.t(check.result.error ? "checkError" : "checking")
  }
  Detail {
    visible: review.domainHit || review.ipHit
    color: Commons.Color.urgent
    text: strings.t(review.domainHit && review.ipHit ? "bothHit" : review.ipHit ? "ipHit" : "domainHit")
  }
  Detail { visible: review.mixed; text: strings.t("mixedDecisions") }
  Detail { visible: !!review.facts?.punycode; text: strings.t("punycode") }
  Detail {
    visible: !!review.facts && check.result.state !== "ready"
    text: strings.t(check.result.state === "expired" ? "expiredLists" : "missingLists")
  }
  Detail {
    visible: review.facts?.ip === "IPv6 unsupported"
    text: strings.t("noV6")
  }
  Detail {
    visible: !review.warning && (review.facts?.domain === "no match" || review.facts?.ip === "no match")
    text: strings.t("noMatch")
  }
  Detail {
    visible: !!review.facts && Snitch.prefs.useOllama
    color: check.result.review ? Commons.Color.urgent : Commons.Color.popups.text
    text: check.result.explanation
      ? strings.t(check.result.review ? "modelWarning" : "modelNote").arg(check.result.explanation)
      : strings.t(check.busy ? "askingModel" : "modelFailure")
  }
}
