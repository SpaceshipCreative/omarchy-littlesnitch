import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Display.js" as Display

BarWidget {
  id: root
  moduleName: "spacedragon.littlesnitch"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight
  property var snapshot: Snitch.feed.dataFrame
  property string display: Snitch.prefs.display
  property bool rates: Snitch.prefs.rates
  property bool popupOpen: false
  readonly property bool opened: popupOpen && popup.visible
  readonly property bool online: snapshot.status === "online"
  readonly property bool warning: online && snapshot.disabled === true
  readonly property bool blocked: online && snapshot.flash === true && Snitch.prefs.flash
  readonly property bool chart: !vertical && display !== "icon"
  readonly property bool numeric: rates && !vertical
  readonly property string statusText: online ? strings.t(warning ? "off" : "on")
    : strings.t(snapshot.status || "offline")
  readonly property string icon: warning ? "󰀪" : blocked ? "󰅙" : online ? "󰳈"
    : snapshot.status === "idle" || snapshot.status === "connecting" ? "󰒙" : "󰦜"

  function open() { popupOpen = true }
  function close() { popupOpen = false }
  Component.onCompleted: Snitch.bars++
  onPopupOpenChanged: Snitch.popups += popupOpen ? 1 : -1
  Component.onDestruction: {
    if (popupOpen) Snitch.popups--
    Snitch.bars--
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.icon
    labelVisible: false
    fixedWidth: root.vertical ? root.barSize : contents.implicitWidth + Style.space(12)
    fixedHeight: root.vertical ? Style.bar.iconSlot : root.barSize
    tooltipText: Display.safe(strings.t("tooltip").arg(root.statusText)
      .arg(root.online && root.snapshot.ready
        ? strings.t("speeds").arg(Snitch.amount(root.snapshot.rx, true)).arg(Snitch.amount(root.snapshot.tx, true))
        : strings.t("open")))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.close()
        Snitch.openMonitor()
      } else if (mouseButton === Qt.LeftButton) {
        if (root.popupOpen) root.close()
        else root.open()
      }
    }

    Row {
      id: contents
      anchors.centerIn: parent
      spacing: Style.space(4)
      scale: button.pressScale

      Plain {
        anchors.verticalCenter: parent.verticalCenter
        text: root.icon
        width: Style.space(14)
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideNone
        font.pixelSize: Style.bar.iconSize + Style.space(2)
        font.family: button.fontFamily
        color: root.warning || root.blocked ? button.activeColor : button.foreground
        opacity: root.online ? 1 : 0.7
      }
      TrafficChart {
        visible: root.chart && Snitch.prefs.live
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(meter ? 14 : 38)
        height: Math.min(Style.space(18), root.barSize - 4)
        compact: true
        meter: root.display === "meter"
        down: Commons.Color.accent
        up: button.foreground
        opacity: root.online ? 1 : 0.4
        samples: !root.online ? [] : meter ? [[root.snapshot.rx, root.snapshot.tx, 0]] : root.snapshot.chart || []
      }
      Plain {
        visible: root.numeric && Snitch.prefs.live
        anchors.verticalCenter: parent.verticalCenter
        color: button.foreground
        width: Math.ceil(font.pixelSize * 7.6)
        horizontalAlignment: Text.AlignRight
        font.pixelSize: Math.max(8, Math.min(Style.font.caption, Math.floor((root.barSize - 2) / 2.6)))
        text: root.online && root.snapshot.ready
          ? "↑ " + Snitch.amount(root.snapshot.tx, true) + "\n↓ " + Snitch.amount(root.snapshot.rx, true) : "—"
      }
    }
  }

  // Omarchy handles keyboard focus and outside clicks on this layer.
  // An extra xdg-popup grab can dismiss the window during the opening click.
  KeyboardPanel {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    focusTarget: panel
    onVisibleChanged: if (!visible && root.popupOpen) root.close()
    contentWidth: fittedContentWidth(Style.space(386))
    contentHeight: fittedContentHeight(panel.item ? panel.item.implicitHeight : 0)
    Loader {
      id: panel
      anchors.fill: parent
      active: popup.visible || root.popupOpen
      Keys.onEscapePressed: root.close()
      sourceComponent: ControlCenter {
        snapshot: root.snapshot
        onDismiss: root.close()
      }
    }
  }
}
