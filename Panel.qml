import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// io.github.sledgehammer1776.showdown settings panel. Every choice is written to this widget's
// entry in ~/.config/omarchy/shell.json, the same way the clock saves its
// format. Live info (status, previews, theme list) comes from the helper's
// status.json.
Panel {
  id: root
  moduleName: "io.github.sledgehammer1776.showdown"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null

  readonly property string helper: {
    var u = Qt.resolvedUrl("cycle.sh").toString()
    return decodeURIComponent(u.replace(/^file:\/\//, ""))
  }
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/io.github.sledgehammer1776.showdown"

  readonly property string themeInterval: String(setting("themeInterval", "1h"))
  readonly property string backgroundInterval: String(setting("backgroundInterval", "5m"))
  readonly property string themeOrder: String(setting("themeOrder", "sequential"))
  readonly property bool paused: setting("paused", false) === true
  readonly property bool pinned: setting("pinned", false) === true

  function feature(key, fallback) {
    var v = setting(key, fallback)
    return v === true
  }
  readonly property bool fPlaylist: feature("featurePlaylist", true)
  readonly property bool fGame: feature("featureGameMode", true)
  readonly property bool fHistory: feature("featureHistory", true)
  readonly property bool fThumbs: feature("featureThumbnails", true)
  readonly property bool fDeal: feature("featureDailyDeal", false)
  readonly property var deal: status.dailyDeal || ({})
  // Optimistic discards: indexes hidden immediately on click, cleared when fresh status arrives.
  property var pendingDiscards: []
  property int pendingDiscardCount: 0
  readonly property var dealCards: {
    var cards = deal.cards || []
    if (pendingDiscards.length === 0) return cards
    return cards.filter(function(c) { return pendingDiscards.indexOf(c.index) < 0 })
  }
  function optimisticDiscard(idx) {
    if (deal.locked === true) return
    if (pendingDiscards.indexOf(idx) >= 0) return
    var already = 5 - (deal.cards || []).length
    if (already + pendingDiscards.length >= 2) return
    pendingDiscards = pendingDiscards.concat([idx])
    pendingDiscardCount++
    root.runHelper(["discard", String(idx)])
  }
  // Debounced slot-time writes: rapid -/+ steps become one shell.json write ~300 ms later.
  property var pendingTimes: ({})
  function queueTimeWrite() { timeWriteTimer.restart() }
  function dealSlotLabel(s) { return s === "morning" ? "Morning" : (s === "afternoon" || s === "evening") ? "Afternoon" : s === "night" ? "Night" : "" }
  function dealSlotTime(s) {
    var pk = s === "morning" ? "dealMorning" : s === "afternoon" ? "dealAfternoon" : "dealNight"
    if (pendingTimes[pk] !== undefined) return String(pendingTimes[pk])
    var t = String(setting(s === "morning" ? "dealMorning" : s === "afternoon" ? "dealAfternoon" : "dealNight", "") || "")
    if (!/^[0-2][0-9]:[0-5][0-9]$/.test(t)) t = String(root.deal[s] || "")
    if (!/^[0-2][0-9]:[0-5][0-9]$/.test(t) && s === "afternoon") t = String(setting("dealEvening", "") || "")
    if (!/^[0-2][0-9]:[0-5][0-9]$/.test(t)) t = s === "morning" ? "06:00" : s === "afternoon" ? "17:00" : "21:00"
    return t
  }
  function dealMinutes(t) { return parseInt(t.slice(0, 2), 10) * 60 + parseInt(t.slice(3, 5), 10) }
  function dealHHMM(mins) {
    mins = ((mins % 1440) + 1440) % 1440
    var h = Math.floor(mins / 60), m = mins % 60
    return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m
  }
  function dealAmPm(t) {
    var h = parseInt(t.slice(0, 2), 10), m = t.slice(3, 5)
    var ap = h < 12 ? "AM" : "PM"
    h = h % 12; if (h === 0) h = 12
    return h + ":" + m + " " + ap
  }
  // Step a slot by +/-30 min, wrapping around midnight. Keeps Morning < Afternoon < Night.
  function stepDealSlot(s, dir) {
    var order = ["morning", "afternoon", "night"]
    var i = order.indexOf(s)
    var cur = dealMinutes(dealSlotTime(s))
    var next = ((cur + dir * 30) % 1440 + 1440) % 1440
    var lo = i > 0 ? dealMinutes(dealSlotTime(order[i - 1])) : -1
    var hi = i < 2 ? dealMinutes(dealSlotTime(order[i + 1])) : 1440
    if (next <= lo || next >= hi) return
    var v = {}
    var key = s === "morning" ? "dealMorning" : s === "afternoon" ? "dealAfternoon" : "dealNight"
    var pt = {}
    for (var k in pendingTimes) pt[k] = pendingTimes[k]
    pt[key] = dealHHMM(next)
    pendingTimes = pt
    queueTimeWrite()
  }
  function setDailyDeal(on) {
    var v = { featureDailyDeal: on }
    // Move the old key over the first time the setting is touched.
    var old = setting("dealEvening", undefined)
    if (old !== undefined) {
      if (setting("dealAfternoon", undefined) === undefined) v.dealAfternoon = old
      v.dealEvening = undefined
    }
    persistSettings(v)
    if (on) runHelper(["apply-slot"])
  }
  function prettySlot(s) {
    var m = s === "morning" ? "Morning" : s === "afternoon" ? "Afternoon" : "Night"
    var t = String(deal[s] || "")
    return m + " " + t
  }
  readonly property var playlist: {
    var p = setting("playlist", [])
    return Array.isArray(p) ? p : []
  }

  readonly property var themeOptions: [
    { value: "off", label: "Off" }, { value: "30m", label: "30min" }, { value: "1h", label: "1h" },
    { value: "2h", label: "2h" }, { value: "3h", label: "3h" }, { value: "6h", label: "6h" },
    { value: "daily", label: "Daily" }
  ]
  readonly property var backgroundOptions: [
    { value: "off", label: "Off" }, { value: "1m", label: "1min" }, { value: "3m", label: "3min" },
    { value: "5m", label: "5min" }, { value: "10m", label: "10min" }, { value: "15m", label: "15min" }
  ]
  readonly property var orderOptions: [
    { value: "sequential", label: "Sequential" }, { value: "random", label: "Random" }
  ]
  readonly property var featureList: [
    { key: "featurePlaylist", label: "Playlist", on: fPlaylist },
    { key: "featureGameMode", label: "Game mode", on: fGame },
    { key: "featureHistory", label: "History & pin", on: fHistory },
    { key: "featureThumbnails", label: "Thumbnails", on: fThumbs },
    { key: "featureDailyDeal", label: "Daily Deal", on: fDeal }
  ]

  property var status: ({})

  function open() { root.controller.show() }
  function close() { root.controller.hide() }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.hostWidget || root, direction)
    return false
  }

  function persistSettings(values) {
    var entry = { id: root.moduleName }
    for (var existing in root.settings) if (existing !== "id") entry[existing] = root.settings[existing]
    for (var key in values) {
      if (values[key] === undefined) delete entry[key]
      else entry[key] = values[key]
    }
    root.settings = entry
    if (root.hostWidget && "settings" in root.hostWidget) root.hostWidget.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
    refreshTimer.restart()
  }

  function runHelper(args) {
    Quickshell.execDetached(["bash", root.helper].concat(args))
    refreshTimer.restart()
  }

  // Newly installed themes are added automatically by the helper.
  // Playlist: turning a theme off when everything is on starts a list of all
  // the others; turning the last missing one back on clears the list (= all).
  function toggleTheme(id) {
    var all = (status.themes || []).map(function(t) { return t.id })
    var list = playlist.slice()
    if (list.length === 0) list = all.slice()
    var i = list.indexOf(id)
    if (i >= 0) list.splice(i, 1)
    else list.push(id)
    if (list.length === 0 || list.length === all.length) list = []
    persistSettings({ playlist: list })
  }

  function themeIncluded(t) {
    if (playlist.length === 0) return true
    return playlist.indexOf(t.id) >= 0
  }

  function fileUrl(p) {
    if (!p) return ""
    return "file://" + String(p).split("/").map(encodeURIComponent).join("/")
  }

  function fmtIn(secs) {
    if (secs === null || secs === undefined) return "off"
    secs = Math.max(0, Math.round(secs))
    if (secs < 60) return secs + "s"
    var m = Math.floor(secs / 60)
    if (m < 60) return m + "m " + (secs % 60) + "s"
    return Math.floor(m / 60) + "h " + (m % 60) + "m"
  }

  function fmtClock(epoch) {
    if (!epoch) return ""
    return Qt.formatTime(new Date(epoch * 1000), "h:mm AP")
  }

  function prettyTheme(name) {
    if (!name) return ""
    return String(name).split("-").map(function(w) { return w.charAt(0).toUpperCase() + w.slice(1) }).join(" ")
  }

  function baseName(p) {
    if (!p) return ""
    var s = String(p)
    return s.substring(s.lastIndexOf("/") + 1)
  }

  readonly property string holdText: {
    var h = status.hold || ""
    if (status.pinned) return "Pinned"
    if (h === "paused") return "Paused"
    if (h.indexOf("game:") === 0) return "Holding for game (" + h.slice(5) + ")"
    return "Running"
  }

  readonly property string statusLine: {
    if (!status || status.theme === undefined) return ""
    var s = "Theme: " + prettyTheme(status.theme)
    if (status.background) s += "\nBackground: " + baseName(status.background)
    s += "\n" + holdText
    if (!status.paused && !status.pinned && String(status.hold || "").indexOf("game:") !== 0) {
      s += "\nNext theme: " + fmtIn(status.nextThemeIn)
      s += "  ·  Next background: " + fmtIn(status.nextBackgroundIn)
    }
    return s
  }

  onOpenedChanged: if (opened) { refreshProc.running = true }
  Component.onCompleted: refreshProc.running = true

  Timer {
    id: timeWriteTimer
    interval: 300
    onTriggered: {
      var v = {}
      var any = false
      for (var k in root.pendingTimes) { v[k] = root.pendingTimes[k]; any = true }
      if (root.pendingTimes.dealAfternoon !== undefined && root.setting("dealEvening", undefined) !== undefined) v.dealEvening = undefined
      if (any) root.persistSettings(v)
      root.pendingTimes = ({})
    }
  }

  FileView {
    path: root.stateDir + "/status.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var s = JSON.parse(text())
        if (s && s.theme !== undefined) {
          root.status = s
          // Drop optimistic discards once the helper's status reflects them (or the deal locked).
          var cards = (s.dailyDeal && s.dailyDeal.cards) || []
          var stillThere = root.pendingDiscards.filter(function(idx) {
            return cards.some(function(c) { return c.index === idx })
          })
          if (s.dailyDeal && s.dailyDeal.locked === true) stillThere = []
          if (stillThere.length !== root.pendingDiscards.length) root.pendingDiscards = stillThere
        }
      } catch (e) { }
    }
  }

  Timer {
    id: refreshTimer
    interval: 250
    onTriggered: refreshProc.running = true
  }

  Timer {
    interval: 5000
    repeat: true
    running: root.opened
    onTriggered: refreshProc.running = true
  }

  Process {
    id: refreshProc
    command: ["bash", root.helper, "status"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { root.status = JSON.parse(text) } catch (e) { }
      }
    }
  }

  component Thumb: Item {
    id: thumb
    property string source: ""
    property string caption: ""
    property bool clickable: false
    property bool current: false
    signal clicked()
    implicitWidth: Style.space(112)
    implicitHeight: Style.space(70) + captionText.implicitHeight + Style.space(4)

    Rectangle {
      id: frame
      width: parent.width
      height: Style.space(70)
      radius: Style.cornerRadius
      color: Qt.alpha(root.barForeground, 0.08)
      border.width: thumb.current ? 2 : 1
      border.color: thumb.current ? Commons.Color.accent : Qt.alpha(root.barForeground, 0.25)
      clip: true

      Image {
        anchors.fill: parent
        anchors.margins: thumb.current ? 2 : 1
        source: root.fileUrl(thumb.source)
        sourceSize.width: 240
        sourceSize.height: 150
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
      }

      MouseArea {
        anchors.fill: parent
        enabled: thumb.clickable
        cursorShape: thumb.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: thumb.clicked()
      }
    }

    Text {
      id: captionText
      anchors.top: frame.bottom
      anchors.topMargin: Style.space(3)
      width: parent.width
      text: thumb.caption
      color: Qt.darker(root.barForeground, 1.2)
      font.family: root.bar && root.bar.fontFamily ? root.bar.fontFamily : Style.font.family
      font.pixelSize: Style.font.caption
      elide: Text.ElideMiddle
      horizontalAlignment: Text.AlignHCenter
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.hostWidget || root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.fittedContentHeight(Math.min(content.implicitHeight, Style.space(620)))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: scroll
        anchors.fill: parent
        contentWidth: width
        contentHeight: content.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
          id: content
          width: scroll.width
          spacing: Style.space(8)

          PanelHero {
            width: parent.width
            title: "Showdown"
            meta: root.holdText
            iconComponent: heroIcon
          }

          Component {
            id: heroIcon
            CardsIcon {
              width: Style.space(26)
              height: Style.space(26)
              color: root.barForeground
              pinned: root.pinned
              paused: root.paused
            }
          }

          PanelSeparator { width: parent.width }

          // ---- Daily Deal (shown only when the Features-section Daily Deal switch is on)
          PanelSeparator { width: parent.width; visible: root.fDeal }

          Column {
            id: dealSection
            width: parent.width
            spacing: Style.space(6)
            visible: root.fDeal

            PanelSectionHeader { width: parent.width; text: "Daily Deal"; foreground: root.barForeground }

            Text {
              width: parent.width
              visible: root.fDeal
              wrapMode: Text.WordWrap
              color: Qt.darker(root.barForeground, 1.15)
              font.family: root.bar && root.bar.fontFamily ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
              text: {
                if (root.dealCards.length === 0) return "Dealing…"
                if (!root.deal.locked) {
                  var n = 0
                  n = 5 - root.dealCards.length
                  return "Click " + (2 - n) + " card" + (2 - n === 1 ? "" : "s") + " to discard. The other 3 become Morning, Afternoon and Night."
                }
                var s = root.dealSlotLabel(root.deal.currentSlot)
                return (root.deal.autoKept ? "Auto-kept 3. " : "") + (s ? "Now: " + s + " slot" : "Slots set") + (root.deal.pendingSlot ? " (waiting)" : "")
              }
            }

            Row {
              id: dealRow
              visible: root.fDeal
              width: parent.width
              spacing: Style.space(6)
              property string dealKey: String(root.deal.dealDay) + "|" + root.dealCards.map(function(c) { return c.id }).join(",")
              onDealKeyChanged: if (root.dealCards.length > 0) dealAnim.restart()

              Repeater {
                model: root.dealCards
                Item {
                  id: card
                  required property var modelData
                  required property int index
                  width: (dealRow.width - 4 * dealRow.spacing) / 5
                  visible: !modelData.discarded
                  height: Style.space(78) + Style.space(30)
                  opacity: modelData.discarded ? 0.35 : 1
                  scale: modelData.discarded ? 0.92 : 1
                  Behavior on opacity { NumberAnimation { duration: 220 } }
                  Behavior on scale { NumberAnimation { duration: 220 } }

                  Rectangle {
                    id: cardFace
                    anchors.top: parent.top
                    width: parent.width
                    height: Style.space(78)
                    radius: Style.cornerRadius
                    color: Qt.alpha(root.barForeground, 0.08)
                    border.width: modelData.slot && modelData.slot === root.deal.currentSlot ? 2 : 1
                    border.color: modelData.slot && modelData.slot === root.deal.currentSlot ? Commons.Color.accent : Qt.alpha(root.barForeground, 0.3)
                    clip: true
                    rotation: modelData.discarded ? -8 : 0
                    Behavior on rotation { NumberAnimation { duration: 220 } }

                    Image {
                      anchors.fill: parent
                      anchors.margins: 2
                      source: root.fileUrl(modelData.preview)
                      sourceSize.width: 200
                      sourceSize.height: 200
                      fillMode: Image.PreserveAspectCrop
                      asynchronous: true
                    }

                    // grey veil on discarded cards
                    Rectangle {
                      anchors.fill: parent
                      color: Qt.alpha("#000000", modelData.discarded ? 0.45 : 0)
                      Behavior on color { ColorAnimation { duration: 220 } }
                    }

                    Text {
                      anchors.centerIn: parent
                      visible: modelData.discarded
                      text: "✕"
                      color: "#ffffff"
                      font.pixelSize: Style.space(22)
                    }

                    MouseArea {
                      anchors.fill: parent
                      enabled: !root.deal.locked
                      cursorShape: !root.deal.locked ? Qt.PointingHandCursor : Qt.ArrowCursor
                      onClicked: root.optimisticDiscard(modelData.index)
                    }
                  }

                  Text {
                    anchors.top: cardFace.bottom
                    anchors.topMargin: Style.space(3)
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    color: modelData.slot ? root.barForeground : Qt.darker(root.barForeground, 1.3)
                    font.family: root.bar && root.bar.fontFamily ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: !!modelData.slot
                    text: modelData.slot ? root.dealSlotLabel(modelData.slot) : (modelData.discarded ? "Discarded" : String(modelData.id))
                  }

                  // deal-in animation: slide from the left and fade, staggered like a shuffle
                  transform: Translate { id: dealShift; x: 0 }
                  SequentialAnimation {
                    id: cardDeal
                    PauseAnimation { duration: card.index * 70 }
                    ParallelAnimation {
                      NumberAnimation { target: dealShift; property: "x"; from: -Style.space(40); to: 0; duration: 260; easing.type: Easing.OutCubic }
                      NumberAnimation { target: card; property: "opacity"; from: 0; to: modelData.discarded ? 0.35 : 1; duration: 260 }
                    }
                  }
                  function dealIn() { cardDeal.restart() }
                }
              }

              SequentialAnimation {
                id: dealAnim
                ScriptAction { script: { for (var i = 0; i < dealRow.children.length; i++) { var ch = dealRow.children[i]; if (ch.dealIn) ch.dealIn() } } }
              }
            }

            RowLayout {
              width: parent.width
              visible: root.fDeal
              spacing: Style.space(6)
              Button {
                text: "Re-deal"
                foreground: root.barForeground
                onClicked: root.runHelper(["redeal"])
              }
              Item { Layout.fillWidth: true }
            }

            // Slot times: label, time as h:mm AM/PM, - / + stepping 30 minutes
            Column {
              width: parent.width
              visible: root.fDeal
              spacing: Style.space(4)

              Text {
                width: parent.width
                text: "Slot start times"
                color: Qt.darker(root.barForeground, 1.2)
                font.family: root.bar && root.bar.fontFamily ? root.bar.fontFamily : Style.font.family
                font.pixelSize: Style.font.caption
              }

              Repeater {
                model: ["morning", "afternoon", "night"]
                RowLayout {
                  id: slotRow
                  required property string modelData
                  width: parent.width
                  spacing: Style.space(6)
                  readonly property bool isCurrent: root.deal.locked === true && root.deal.currentSlot === slotRow.modelData

                  Text {
                    Layout.preferredWidth: Style.space(90)
                    text: root.dealSlotLabel(slotRow.modelData)
                    color: slotRow.isCurrent ? Commons.Color.accent : root.barForeground
                    font.bold: slotRow.isCurrent
                    font.family: root.bar && root.bar.fontFamily ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.body
                  }

                  Item { Layout.fillWidth: true }

                  Button {
                    text: "−"
                    tooltipText: root.dealSlotLabel(slotRow.modelData) + " 30 minutes earlier"
                    foreground: root.barForeground
                    onClicked: root.stepDealSlot(slotRow.modelData, -1)
                  }

                  Text {
                    Layout.preferredWidth: Style.space(76)
                    horizontalAlignment: Text.AlignHCenter
                    text: root.dealAmPm(root.dealSlotTime(slotRow.modelData))
                    color: root.barForeground
                    font.family: root.bar && root.bar.fontFamily ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.body
                  }

                  Button {
                    text: "+"
                    tooltipText: root.dealSlotLabel(slotRow.modelData) + " 30 minutes later"
                    foreground: root.barForeground
                    onClicked: root.stepDealSlot(slotRow.modelData, 1)
                  }
                }
              }
            }
          }

          // ---- Theme rotation
          PanelSectionHeader { width: parent.width; text: root.fDeal ? "Theme rotation (overridden by Daily Deal)" : "Theme rotation"; foreground: root.barForeground }

          Flow {
            width: parent.width
            spacing: Style.space(4)
            Repeater {
              model: root.themeOptions
              Button {
                required property var modelData
                text: modelData.label
                selected: !root.fDeal && root.themeInterval === modelData.value
                enabled: !root.fDeal
                opacity: root.fDeal ? 0.4 : 1
                foreground: root.barForeground
                onClicked: root.persistSettings({ themeInterval: modelData.value })
              }
            }
          }

          Flow {
            width: parent.width
            spacing: Style.space(4)
            Repeater {
              model: root.orderOptions
              Button {
                required property var modelData
                text: modelData.label
                selected: root.themeOrder === modelData.value
                foreground: root.barForeground
                onClicked: root.persistSettings({ themeOrder: modelData.value })
              }
            }
          }

          // ---- Background rotation
          PanelSectionHeader {
            width: parent.width
            text: "Background rotation (current theme only)"
            foreground: root.barForeground
          }

          Flow {
            width: parent.width
            spacing: Style.space(4)
            Repeater {
              model: root.backgroundOptions
              Button {
                required property var modelData
                text: modelData.label
                selected: root.backgroundInterval === modelData.value
                foreground: root.barForeground
                onClicked: root.persistSettings({ backgroundInterval: modelData.value })
              }
            }
          }

          PanelSeparator { width: parent.width }

          RowLayout {
            width: parent.width
            spacing: Style.space(6)
            Button {
              Layout.fillWidth: true
              text: root.paused ? "Resume" : "Pause"
              foreground: root.barForeground
              onClicked: root.persistSettings({ paused: !root.paused })
            }
            Button {
              Layout.fillWidth: true
              text: "Next theme now"
              foreground: root.barForeground
              onClicked: root.runHelper(["next-theme"])
            }
            Button {
              Layout.fillWidth: true
              text: "Next background now"
              foreground: root.barForeground
              onClicked: root.runHelper(["next-bg"])
            }
          }

          PanelSeparator { width: parent.width }

          // ---- Features: one on/off switch per feature
          PanelSectionHeader { width: parent.width; text: "Features"; foreground: root.barForeground }

          Grid {
            width: parent.width
            columns: 2
            columnSpacing: Style.space(8)
            rowSpacing: Style.space(4)
            Repeater {
              model: root.featureList
              Toggle {
                required property var modelData
                width: (parent.width - Style.space(8)) / 2
                label: modelData.label
                checked: modelData.on
                foreground: root.barForeground
                onClicked: {
                  if (modelData.key === "featureDailyDeal") { root.setDailyDeal(!modelData.on); return }
                  var v = {}
                  v[modelData.key] = !modelData.on
                  root.persistSettings(v)
                }
              }
            }
          }

          PanelSeparator { width: parent.width }

          // ---- Thumbnails
          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.fThumbs

            PanelSectionHeader { width: parent.width; text: "Previews"; foreground: root.barForeground }

            Flow {
              width: parent.width
              spacing: Style.space(6)
              Thumb {
                caption: "Now"
                current: true
                source: root.status.background || ""
              }
              Thumb {
                caption: "Next background"
                source: root.status.nextBackground || ""
                clickable: true
                onClicked: root.runHelper(["next-bg"])
              }
              Thumb {
                caption: "Next theme: " + root.prettyTheme(root.status.nextTheme || "")
                source: root.status.nextThemePreview || ""
                clickable: true
                onClicked: root.runHelper(["next-theme"])
              }
            }

            PanelSectionHeader {
              width: parent.width
              text: "Backgrounds in " + root.prettyTheme(root.status.theme || "")
              foreground: root.barForeground
            }

            Grid {
              width: parent.width
              columns: 3
              columnSpacing: Style.space(6)
              rowSpacing: Style.space(6)
              Repeater {
                model: root.status.backgrounds || []
                Thumb {
                  required property string modelData
                  width: (parent.width - 2 * Style.space(6)) / 3
                  source: modelData
                  caption: root.baseName(modelData)
                  current: modelData === root.status.background
                  clickable: true
                  onClicked: root.runHelper(["set-bg", modelData])
                }
              }
            }
          }

          PanelSeparator { width: parent.width; visible: root.fThumbs }

          // ---- Playlist
          Column {
            width: parent.width
            spacing: Style.space(4)
            visible: root.fPlaylist

            PanelSectionHeader {
              width: parent.width
              text: root.playlist.length === 0 ? "Theme playlist (all on)" : "Theme playlist (" + root.playlist.length + " on)"
              foreground: root.barForeground
            }

            Grid {
              width: parent.width
              columns: 2
              columnSpacing: Style.space(8)
              rowSpacing: Style.space(2)
              Repeater {
                model: root.status.themes || []
                Toggle {
                  required property var modelData
                  width: (parent.width - Style.space(8)) / 2
                  label: root.prettyTheme(modelData.id) + (modelData.mode === "light" ? " ☀" : "")
                  checked: root.themeIncluded(modelData)
                  foreground: root.barForeground
                  onClicked: root.toggleTheme(modelData.id)
                }
              }
            }
          }

          RowLayout {
            width: parent.width
            spacing: Style.space(6)
            visible: root.fHistory
            Button {
              Layout.fillWidth: true
              text: root.pinned ? "Unpin" : "Pin"
              foreground: root.barForeground
              selected: root.pinned
              onClicked: root.persistSettings({ pinned: !root.pinned })
            }
            Button {
              Layout.fillWidth: true
              text: "Previous theme"
              foreground: root.barForeground
              onClicked: root.runHelper(["prev-theme"])
            }
            Button {
              Layout.fillWidth: true
              text: "Previous background"
              foreground: root.barForeground
              onClicked: root.runHelper(["prev-bg"])
            }
          }

          Text {
            width: parent.width
            visible: text !== ""
            text: root.statusLine
            color: Qt.darker(root.barForeground, 1.3)
            font.family: root.bar && root.bar.fontFamily ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }
        }
      }
    }
  }
}
