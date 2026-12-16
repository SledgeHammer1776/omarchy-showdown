import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// io.github.sledgehammer1776.showdown — bar button that opens the cycle settings panel and, on one
// instance only, drives the rotation helper every 15 seconds.
BarWidget {
  id: root
  moduleName: "io.github.sledgehammer1776.showdown"

  readonly property string helper: {
    var u = Qt.resolvedUrl("cycle.sh").toString()
    return decodeURIComponent(u.replace(/^file:\/\//, ""))
  }
  readonly property bool paused: setting("paused", false) === true
  readonly property var peers: bar && typeof bar.moduleWidgets === "function"
    ? bar.moduleWidgets(moduleName) : []
  // Only the first live copy of the widget ticks; the helper's flock is a
  // second guard against overlapping runs.
  readonly property bool isDriver: peers.length === 0 || peers[0] === root

  property string hold: ""
  property bool pinnedState: false

  readonly property string iconTooltip: {
    if (root.pinnedState) return "Showdown (pinned)"
    if (root.paused) return "Showdown (paused)"
    if (root.hold.indexOf("game:") === 0) return "Showdown (holding: " + root.hold.slice(5) + ")"
    if (root.hold === "battery") return "Showdown (held on battery)"
    if (root.hold === "battery-slow") return "Showdown (slower on battery)"
    return "Showdown"
  }

  readonly property bool opened: panelLoader.item
    ? panelLoader.item.opened === true
    : false
  readonly property bool popoutSwitchClosing: panelLoader.item
    ? panelLoader.item.popoutSwitchClosing === true
    : false

  function open() {
    if (panelLoader.item) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }

  function toggle() {
    if (panelLoader.item) panelLoader.item.toggle()
  }

  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  function runHelper(args) {
    Quickshell.execDetached(["bash", root.helper].concat(args))
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: {
    injectPanel()
    if (root.isDriver) Qt.callLater(function() { root.runHelper(["tick"]) })
  }

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  Timer {
    id: cycleTick
    interval: 15000
    repeat: true
    running: root.isDriver
    triggeredOnStart: true
    onTriggered: { root.runHelper(["tick"]) }
  }

  // The helper writes its status after every tick; the icon reflects holds.
  FileView {
    path: Quickshell.env("HOME") + "/.local/state/io.github.sledgehammer1776.showdown/status.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.readStatus(text())
    onFileChanged: reload()
  }

  property string lastSeenTheme: ""
  property string lastSeenBg: ""

  function readStatus(t) {
    try {
      var s = JSON.parse(t)
      root.hold = s.hold || ""
      root.pinnedState = s.pinned === true
      var th = s.theme || ""
      var bg = s.background || ""
      if (root.lastSeenTheme !== "" && (th !== root.lastSeenTheme || bg !== root.lastSeenBg))
        cards.shuffle()
      root.lastSeenTheme = th
      root.lastSeenBg = bg
    } catch (e) { }
  }

  ShellIpc {
    target: "io.github.sledgehammer1776.showdown"

    function tick(): void { root.runHelper(["tick"]) }
    function nextTheme(): void { root.runHelper(["next-theme"]); root.shuffleIcon() }
    function nextBackground(): void { root.runHelper(["next-bg"]); root.shuffleIcon() }
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: ""
    labelVisible: false
    hasVisualContent: true
    tooltipText: root.iconTooltip
    onPressed: function(b) {
      if (b === Qt.LeftButton) root.toggle()
      else if (b === Qt.RightButton) { cards.shuffle(); root.runHelper(["next-bg"]) }
      else if (b === Qt.MiddleButton) { cards.shuffle(); root.runHelper(["next-theme"]) }
    }

    CardsIcon {
      id: cards
      anchors.centerIn: parent
      width: Style.space(18)
      height: Style.space(18)
      color: button.foreground
      paused: root.paused
      pinned: root.pinnedState
      holding: root.hold.indexOf("game:") === 0
    }
  }

  function shuffleIcon() { cards.shuffle() }
}
