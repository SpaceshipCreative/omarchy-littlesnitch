import QtQuick
import QtQuick.Layouts
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Display.js" as Display

Column {
  id: editor
  required property var source
  required property bool busy
  required property string problem
  signal cancel()
  signal review(var draft)
  spacing: Style.space(9)
  readonly property color ink: Commons.Color.popups.text
  readonly property bool fromApp: !!source?.validApp
  property bool specific: fromApp || !!source?.row
  property bool wholeApp: !!source?.wholeApp
  property bool subdomains: !!source?.domain
  property int direction: source?.direction || (source?.row ? 0 : 1)
  property int duration: 0
  property int protocol: 31
  readonly property bool hasPorts: [2,4,8].includes(protocol)
  readonly property string address: target.text.trim()
  readonly property bool ip: /^[a-fA-F0-9:.]+(\/[0-9]+)?$/.test(address)
    && (address.includes(":") || /^[0-9./]+$/.test(address))
  readonly property bool named: !wholeApp && !ip
  readonly property bool ready: !busy && direction > 0 && (wholeApp || !!address)
    && (!specific || !!executable.text.trim())
  function draft() {
    return {direction, duration, protocol, port: hasPorts && ports.text.trim() ? ports.text.trim() : "Any",
      name: specific ? executable.text.trim() : "",
      via: specific && fromApp ? source.via || "" : "",
      remote: wholeApp ? "" : address,
      scope: wholeApp ? "any" : ip ? "ipAddresses" : subdomains ? "domains" : "hosts"}
  }
  function chooseApp(all) {
    wholeApp = all
    if (all) specific = true
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  component Label: Plain {
    width: parent.width
    font.bold: true
    wrapMode: Text.Wrap
  }
  component Hint: Plain {
    width: parent.width
    opacity: 0.82
    wrapMode: Text.WrapAnywhere
    font.pixelSize: Style.font.bodySmall
  }
  component Choice: Button {
    Layout.fillWidth: true
    Layout.preferredWidth: 1
    horizontalPadding: Style.space(4)
    verticalPadding: Style.space(6)
    fontSize: Style.font.body
    foreground: editor.ink
    bordered: true
    focusable: true
  }
  component Input: RowLayout {
    id: box
    property alias text: field.text
    property alias placeholder: field.placeholderText
    function start() {field.forceActiveFocus()}
    width: parent.width
    TextField {
      id: field
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      maximumLength: 512
      foreground: editor.ink
      onAccepted: if (editor.ready) editor.review(editor.draft())
    }
    Button {
      text: Display.safe(strings.t("paste"))
      foreground: editor.ink
      onClicked: { field.forceActiveFocus(); field.selectAll(); field.paste() }
    }
  }
  Label { text: strings.t("quickBlock"); font.pixelSize: Style.font.heading }
  RowLayout {
    width: parent.width
    Choice {
      text: Display.safe(strings.t("destination"))
      selected: !editor.wholeApp
      onClicked: editor.chooseApp(false)
    }
    Choice {
      text: Display.safe(strings.t("entireApp"))
      selected: editor.wholeApp
      onClicked: editor.chooseApp(true)
    }
  }
  Input {
    id: target
    objectName: "destination"
    visible: !editor.wholeApp
    placeholder: strings.t("addressHint")
    text: editor.source?.preferIp ? editor.source.ip : editor.source?.dns || editor.source?.ip || ""
  }
  RowLayout {
    width: parent.width
    visible: !!editor.source?.dns && !!editor.source?.ip && !editor.wholeApp
    Choice {
      text: Display.safe(strings.t("useName"))
      selected: target.text === editor.source?.dns
      onClicked: target.text = editor.source.dns
    }
    Choice {
      text: Display.safe(strings.t("useIp"))
      selected: target.text === editor.source?.ip
      onClicked: target.text = editor.source.ip
    }
  }
  RowLayout {
    width: parent.width
    visible: editor.named
    Plain { Layout.fillWidth: true; text: strings.t("subdomains") }
    ToggleSwitch { trackHeight: Style.space(16); checked: editor.subdomains; onToggled: editor.subdomains = !checked }
  }
  Label { text: strings.t("applyTo") }
  RowLayout {
    width: parent.width
    visible: !editor.wholeApp
    Choice {
      text: Display.safe(strings.t("allApps"))
      selected: !editor.specific
      onClicked: editor.specific = false
    }
    Choice {
      text: Display.safe(strings.t(editor.fromApp ? "thisApp" : "oneApp"))
      selected: editor.specific
      onClicked: editor.specific = true
    }
  }
  Input {
    id: executable
    objectName: "executable"
    visible: editor.specific && !editor.fromApp
    placeholder: strings.t("pathHint")
    text: editor.fromApp ? editor.source.name : ""
  }
  Hint {
    visible: editor.specific && editor.fromApp
    text: editor.source?.via ? strings.t("via").arg(executable.text).arg(editor.source.via) : executable.text
  }
  Hint { visible: editor.wholeApp; text: strings.t("entireHint") }
  Label { text: strings.t("direction") }
  RowLayout {
    width: parent.width
    Repeater {
      model: ["outgoing","incoming","both"]
      Choice {
        required property int index
        required property string modelData
        text: Display.safe(strings.t(modelData))
        selected: editor.direction === index + 1
        onClicked: editor.direction = index + 1
      }
    }
  }
  Hint { visible: !editor.direction; text: strings.t("chooseDirection") }
  Label { text: strings.t("protocol") }
  RowLayout {
    width: parent.width
    Repeater {
      model: [31, 2, 4, 8, 1, 16]
      Choice {
        required property int modelData
        text: Display.safe(strings.t("protocol" + modelData))
        selected: editor.protocol === modelData
        onClicked: editor.protocol = modelData
      }
    }
  }
  Input {
    id: ports
    objectName: "ports"
    visible: editor.hasPorts
    placeholder: strings.t("portHint")
  }
  Choice {
    width: parent.width
    visible: !editor.wholeApp && !!editor.source?.observedPort && [2,4,8].includes(editor.source?.observedProtocol)
    text: visible ? Display.safe(strings.t("useObserved").arg(strings.t("protocol" + editor.source.observedProtocol))
      .arg(editor.source.observedPort)) : ""
    onClicked: {
      editor.protocol = editor.source.observedProtocol
      ports.text = String(editor.source.observedPort)
    }
  }
  Label { text: strings.t("duration") }
  RowLayout {
    width: parent.width
    Repeater {
      model: [0, 900, 3600, 86400]
      Choice {
        required property int modelData
        text: Display.safe(strings.t("duration" + modelData))
        selected: editor.duration === modelData
        onClicked: editor.duration = modelData
      }
    }
  }
  Hint { visible: editor.duration > 0; text: strings.t("timedHint") }
  Hint { visible: !!editor.problem; text: editor.problem ? strings.t(editor.problem) : ""; color: Commons.Color.urgent }
  RowLayout {
    width: parent.width
    Choice { text: Display.safe(strings.t("cancel")); enabled: !editor.busy; onClicked: editor.cancel() }
    Choice {
      objectName: "review"
      text: Display.safe(strings.t("review"))
      enabled: editor.ready
      opacity: enabled ? 1 : 0.5
      selected: enabled
      onClicked: editor.review(editor.draft())
    }
  }
  Component.onCompleted: if (!wholeApp && !address) Qt.callLater(() => target.start())
}
