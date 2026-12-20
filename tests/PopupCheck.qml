import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Ui
import qs.Commons
import "plugin" as P

ShellRoot {
  id: root
  property var widget
  property var popup
  property var button
  property int step: 0

  function find(item, matches) {
    if (!item || !item.visible) return null
    if (matches(item)) return item
    for (const child of item.children || []) {
      const match = find(child, matches)
      if (match) return match
    }
    return null
  }

  function check(ok, label) {
    if (!ok) {
      timer.stop()
      console.error("FAIL popup", label)
      Qt.quit()
      throw Error(label)
    }
  }

  function content() {
    return Array.from(popup.contentItem).find(child => child.item)
  }

  function click(text) {
    const target = find(content(), item => item.text === text && typeof item.clicked === "function")
    check(target && target.enabled, text)
    target.clicked()
  }

  function verifyOpen() {
    check(widget.opened && popup.visible && popup.backingWindowVisible && popup.open
          && api.activePopout === widget && P.Snitch.popups === 1, "unexpected dismissal at step " + step)
    const panel = content()
    check(panel && panel.visible && panel.width > 0 && panel.height > 0, "empty panel")
  }

  PluginBarApi {
    id: api
    pluginId: "spacedragon.littlesnitch"
    moduleName: pluginId
    barForeground: "white"
    fontFamily: Style.font.family
    barSize: Style.bar.sizeHorizontal
    _requestPopout: function(owner) { activePopout = owner }
    _releasePopout: function(owner) { activePopout = null }
    _registerClickTarget: function(target) { root.button = target }
  }

  PanelWindow {
    anchors { top: true; right: true }
    margins { right: 100; top: 32 }
    implicitWidth: 160
    implicitHeight: api.barSize
    exclusiveZone: 0
    WlrLayershell.namespace: "snitch-popup-check"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    color: "#18181a"
    Item { id: host; anchors.fill: parent }
  }

  Timer {
    id: timer
    running: true
    repeat: true
    interval: 450
    onTriggered: {
      const n = ++root.step
      if (n === 1) {
        const comp = Qt.createComponent(Qt.resolvedUrl("plugin/BarWidget.qml"))
        root.check(comp.status === Component.Ready, comp.errorString())
        root.widget = comp.createObject(host, {bar:api})
        root.widget.anchors.centerIn = host
        root.popup = Array.from(root.widget.data).find(c => c && c.anchorItem === root.widget)
        root.check(root.button && root.popup, "bar registration")
      } else if (n === 2) {
        root.button.triggerPress(Qt.LeftButton)
      } else if (n === 10) {
        root.check(!root.popup.visible && !root.widget.opened && P.Snitch.popups === 0, "second click")
        root.widget.open()
      } else if (n === 12) {
        root.check(!root.popup.visible && !api.activePopout && !P.Snitch.popups, "close")
        root.check(Object.keys(P.Snitch.subscribers).length === 0, "subscriptions after close")
        console.log("PASS popup, Connections, Quick Block focus, close and reopen")
        Qt.quit()
      } else {
        root.verifyOpen()
        if (n === 5) root.click("View & block connections")
        if (n === 6) root.click("Back to Activity")
        if (n === 7) root.click("Quick Block")
        if (n === 8) {
          const destination = root.find(root.content(), item => item.objectName === "destination")
          root.check(root.find(destination, item => item.activeFocus && typeof item.paste === "function"),
                     "Quick Block keyboard focus")
          root.click("Cancel")
        }
        if (n === 9) root.button.triggerPress(Qt.LeftButton)
        if (n === 11) root.popup.close()
      }
    }
  }
}
