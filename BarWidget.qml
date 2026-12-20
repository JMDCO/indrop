import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// InDrop: a pointer icon in the bar that opens a card of per-device pointer
// settings. Device discovery and every write go through bin/indrop, which
// treats device names as data and applies changes with `hyprctl eval`.
// Idle cost: nothing runs until the card is opened; while it is open the
// device list is rescanned every few seconds so hotplugged (USB or
// Bluetooth) pointers appear and disappear.
BarWidget {
  id: root
  moduleName: "jmdco.indrop"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string backend: decodeURIComponent(Qt.resolvedUrl("bin/indrop").toString().replace(/^file:\/\//, ""))
  readonly property string autotuneBackend: decodeURIComponent(Qt.resolvedUrl("bin/indrop-autotune").toString().replace(/^file:\/\//, ""))

  property bool popupOpen: false
  property var devices: []
  property var autotune: ({})
  property var autotuneQueue: []
  property bool persisting: true
  property bool logitech: false
  property bool solaarInstalled: true
  property bool solaarDismissed: false
  property bool loaded: false
  property string errorText: ""
  property bool showKeyboardPointers: false
  property var expanded: ({})
  property bool dragging: false
  property bool editing: false
  property int skippedRefreshes: 0

  // Inline confirm for the whole-device reset: holds the id of the device
  // whose "Reset this device to defaults" button was clicked once, or "".
  property string resetConfirmId: ""
  readonly property string currentDeviceId: currentDevice ? currentDevice.id : ""

  function armResetConfirm(devId) {
    resetConfirmId = devId
    resetConfirmTimer.restart()
  }
  function cancelResetConfirm() {
    resetConfirmTimer.stop()
    resetConfirmId = ""
  }

  Timer {
    id: resetConfirmTimer
    interval: 5000
    onTriggered: root.resetConfirmId = ""
  }

  onCurrentDeviceIdChanged: cancelResetConfirm()

  // Latest wanted value per "deviceId|key"; one backend call runs at a time
  // and the newest value wins, so a dragged slider never queues up stale work.
  property var pending: ({})
  property var pendingOrder: []

  readonly property var pointerDevices: devices.filter(function(d) { return d.role === "pointer" })
  readonly property var keyboardPointers: devices.filter(function(d) { return d.role !== "pointer" })
  // One tab per device: regular pointers first, keyboard pointers last.
  // Keyboard mouse functions are hidden unless the user opts in from the bottom of the panel.
  readonly property var tabDevices: pointerDevices.concat(showKeyboardPointers ? keyboardPointers : [])
  property string selectedId: ""
  readonly property var currentDevice: {
    for (var i = 0; i < tabDevices.length; i++)
      if (tabDevices[i].id === selectedId) return tabDevices[i]
    return tabDevices.length > 0 ? tabDevices[0] : null
  }
  // Short tab label: drop the vendor (first word, or "Name Inc.") so tabs fit.
  function tabLabel(d) {
    var n = String(d.name || "").trim()
    var m = n.match(/^\S+\s+(Inc\.?|Corp\.?|Ltd\.?|Co\.?)\s+(.+)$/)
    if (m) return m[2]
    var w = n.split(/\s+/)
    while (w.length > 2 && w[0] === w[1]) w.shift()
    // Only drop a leading brand name; "MX Master" must keep its "MX".
    var brands = ["logitech", "apple", "keychron", "razer", "microsoft", "corsair", "steelseries", "kensington",
                  "elecom", "hp", "dell", "lenovo", "asus", "glorious", "zowie", "pulsar", "lamzu", "ploopy",
                  "synaptics", "elan", "wacom", "8bitdo", "hyperx", "roccat", "cooler", "redragon", "nulea"]
    if (w.length > 1 && brands.indexOf(w[0].toLowerCase()) >= 0) w.shift()
    // Bluetooth HID names often end in a redundant "Mouse" ("MX Master 3S M Mouse").
    if (w.length > 2 && /^mouse$/i.test(w[w.length - 1])) w.pop()
    return w.join(" ")
  }
  readonly property var tabOptions: tabDevices.map(function(d) { return { value: d.id, label: d.asleep ? strings.t("tab.asleep").arg(tabLabel(d)) : tabLabel(d), icon: d.role === "pointer" ? "" : "\u{F030C}", tooltip: d.role === "pointer" ? d.name : strings.t("keyboardPointer.tooltip").arg(d.name) } })

  function close() { popupOpen = false }

  function refresh() {
    if (!listProc.running) listProc.running = true
  }

  function isExpanded(d, index) {
    if (expanded[d.id] !== undefined) return expanded[d.id]
    return index === 0
  }

  function toggleExpanded(d, index) {
    var e = Object.assign({}, expanded)
    e[d.id] = !isExpanded(d, index)
    expanded = e
  }

  function localSet(devId, key, value) {
    var list = devices.slice()
    for (var i = 0; i < list.length; i++) {
      if (list[i].id === devId) {
        var d = Object.assign({}, list[i])
        d.values = Object.assign({}, d.values)
        d.values[key] = value
        list[i] = d
      }
    }
    devices = list
  }

  function setValue(devId, key, value) {
    // While a slider is held, the slider itself shows the value; rebuilding
    // the device list mid-drag would recreate the slider under the pointer.
    if (!dragging) localSet(devId, key, value)
    var tag = devId + "|" + key
    var p = Object.assign({}, pending)
    p[tag] = { op: "set", id: devId, key: key, value: String(value) }
    pending = p
    if (pendingOrder.indexOf(tag) < 0) pendingOrder = pendingOrder.concat([tag])
    pump()
  }

  function resetKeys(devId, keys) {
    var tag = devId + "|reset|" + keys
    var p = Object.assign({}, pending)
    p[tag] = { op: "reset", id: devId, key: keys }
    pending = p
    if (pendingOrder.indexOf(tag) < 0) pendingOrder = pendingOrder.concat([tag])
    pump()
  }

  function pump() {
    if (actionProc.running || pendingOrder.length === 0) return
    var tag = pendingOrder[0]
    pendingOrder = pendingOrder.slice(1)
    var job = pending[tag]
    var p = Object.assign({}, pending)
    delete p[tag]
    pending = p
    if (!job) { pump(); return }
    if (job.op === "set") actionProc.command = [backend, "set", job.id, job.key, job.value]
    else if (job.key) actionProc.command = [backend, "reset", job.id, job.key]
    else actionProc.command = [backend, "reset", job.id]
    actionProc.needsRefresh = job.op === "reset"
    actionProc.running = true
  }

  function installLoader() {
    actionProc.command = [backend, "install-hypr"]
    actionProc.needsRefresh = true
    actionProc.running = true
  }

  function kindLabel(d) {
    var k = d.role === "pointer" ? strings.t("kind." + d.kind) : strings.t("kind.keyboardPointer")
    var bus = d.bus === "bluetooth" ? strings.t("bus.bluetooth") : (d.bus === "usb" ? strings.t("bus.usb") : "")
    return bus ? strings.t("kindBus").arg(k).arg(bus) : k
  }

  // Battery for the header: icon + short text, or "Off" for a sleeping receiver mouse.
  function batteryText(d) {
    if (d.asleep) return strings.t("battery.off")
    var b = d.battery
    if (!b) return ""
    if (b.percent !== null && b.percent !== undefined) return b.percent + "%"
    // Coarse driver levels only: show an estimated percentage.
    var est = { full: 100, high: 75, normal: 50, low: 20, critical: 5 }[String(b.level).toLowerCase()]
    return est !== undefined ? "~" + est + "%" : ""
  }
  function batteryIcon(d) {
    if (d.asleep) return "\u{F0091}"
    var b = d.battery
    if (!b) return ""
    if (b.charging) return "\u{F0084}"
    var pct = b.percent
    if (pct === null || pct === undefined) {
      var lv = { full: 100, high: 80, normal: 50, low: 20, critical: 5 }[String(b.level).toLowerCase()]
      pct = lv === undefined ? -1 : lv
    }
    if (pct < 0) return "\u{F0091}"
    if (pct >= 95) return "\u{F0079}"
    var steps = ["\u{F007A}", "\u{F007B}", "\u{F007C}", "\u{F007D}", "\u{F007E}", "\u{F007F}", "\u{F0080}", "\u{F0081}", "\u{F0082}"]
    return steps[Math.max(0, Math.min(8, Math.floor(pct / 10) - 1 < 0 ? 0 : Math.floor(pct / 10) - 1))]
  }

  function capsLabel(d) {
    var c = d.caps || {}
    var parts = []
    if (d.kind === "touchpad") {
      if (c.fingers) parts.push(strings.t("caps.fingers").arg(c.fingers))
      parts.push(c.clickpad ? strings.t("caps.clickpad") : strings.t("caps.buttons").arg(c.buttonCount))
    } else {
      var wheels = []
      if (c.verticalWheel) wheels.push(strings.t("caps.vwheel"))
      if (c.horizontalWheel) wheels.push(strings.t("caps.hwheel"))
      if (wheels.length) parts.push(wheels.join(" + ") + (c.hiResWheel ? " " + strings.t("caps.hires") : ""))
      parts.push(strings.t("caps.buttons").arg(c.buttonCount))
      var side = (c.buttons || []).filter(function(b) { return b === "side" || b === "extra" })
      if (side.length) parts.push(strings.t("caps.backForward"))
      if (c.keyboardInterface && d.role === "pointer") parts.push(strings.t("caps.macroKeys"))
    }
    return parts.join(" · ")
  }

  // Display units are always a multiplier (×1.00 = system/Hyprland default).
  // Pointer speed: Hyprland sensitivity s in [-1, 1] is shown as s + 1 (×0.00..×2.00).
  // Scroll speed: shown = stored / system default, stored = default × shown.
  function scrollDefault(d) {
    var n = Number(d && d.defaults && d.defaults.scroll_factor)
    return (isFinite(n) && n > 0) ? n : 1
  }
  function sensitivityShown(s) {
    return (Number(s) || 0) + 1
  }
  function shownToSensitivity(x) {
    var n = Math.round((Number(x) - 1) * 100) / 100
    if (n < -1) n = -1
    if (n > 1) n = 1
    return n
  }
  function scrollShown(d) {
    var def = root.scrollDefault(d)
    var cur = Number(d && d.values && d.values.scroll_factor)
    if (!isFinite(cur)) cur = def
    return cur / def
  }
  function shownToScroll(x, d) {
    var n = root.scrollDefault(d) * Number(x)
    if (n < 0.05) n = 0.05
    if (n > 5) n = 5
    return Math.round(n * 1000) / 1000
  }

  function onBackendError(text) {
    try {
      var r = JSON.parse(text)
      if (r && r.ok === false) {
        errorText = String(r.error || "error").slice(0, 200)
        // The device list is probably stale (device swapped or unplugged): reload it now.
        Qt.callLater(refresh)
      }
      else errorText = ""
    } catch (e) {
      errorText = ""
    }
  }

  Process {
    id: listProc
    command: [root.backend, "list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (root.dragging || root.editing || actionProc.running || root.pendingOrder.length > 0) {
          // A slider or field destroyed mid-drag (device unplugged) can leave these stuck,
          // which would freeze the device list. Give up waiting after ~15 s.
          if (++root.skippedRefreshes < 5) return
          root.dragging = false
          root.editing = false
        }
        root.skippedRefreshes = 0
        try {
          var r = JSON.parse(text)
          if (!r.ok) { root.errorText = String(r.error || "").slice(0, 200); return }
          root.devices = (r.devices || []).slice(0, 32)
          root.errorText = ""
          root.persisting = !!r.persisting
          root.logitech = !!r.logitech
          root.solaarInstalled = !!r.solaar
          root.solaarDismissed = !!r.solaarPromptDismissed
          root.showKeyboardPointers = !!r.showKeyboardPointers
          root.autotune = r.autotune || ({})
          root.loaded = true
        } catch (e) {
          root.errorText = strings.t("error.backend")
        }
      }
    }
  }

  Process {
    id: solaarProc
    onExited: Qt.callLater(root.refresh)
  }

  Process {
    id: autotuneProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var r = JSON.parse(text)
          if (r && r.ok === false) {
            root.errorText = String(r.error || "error").slice(0, 200)
          } else if (r && r.status) {
            root.autotune = r.status
            root.errorText = ""
          }
        } catch (e) {
          root.errorText = strings.t("error.backend")
        }
      }
    }
    onExited: {
      if (root.autotuneQueue.length > 0) Qt.callLater(root.pumpAutotune)
      else Qt.callLater(root.refresh)
    }
  }

  function pumpAutotune() {
    if (autotuneProc.running || autotuneQueue.length === 0) return
    var nextArgs = autotuneQueue[0]
    autotuneQueue = autotuneQueue.slice(1)
    autotuneProc.command = [autotuneBackend].concat(nextArgs)
    autotuneProc.running = true
  }

  function runAutotune(args) {
    autotuneQueue = autotuneQueue.concat([args])
    pumpAutotune()
  }

  function solaarAction(cmd) {
    if (cmd === "solaar-dismiss") solaarDismissed = true
    solaarProc.command = [backend, cmd]
    solaarProc.running = true
  }
  // "Report an issue": the backend prints a prefilled GitHub issue URL (versions, anonymized
  // device list, recent log). We only open it in the browser; nothing is sent from here.
  Process {
    id: reportProc
    command: [root.backend, "report", "--url"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var url = text.trim()
        if (/^https:\/\/github\.com\/JMDCO\/indrop\/issues\/new\?[^\s]+$/.test(url))
          Util.execArgv(["xdg-open", url])
      }
    }
  }
  function reportIssue() {
    if (reportProc.running) return
    reportProc.running = true
    close()
  }
  function setKeyboardPointers(show) {
    showKeyboardPointers = show
    solaarProc.command = [backend, "keyboard-pointers", show ? "show" : "hide"]
    solaarProc.running = true
  }

  Process {
    id: actionProc
    property bool needsRefresh: false
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.onBackendError(text) }
    onExited: {
      if (needsRefresh || root.pendingOrder.length === 0) Qt.callLater(root.refresh)
      Qt.callLater(root.pump)
    }
  }

  Timer {
    interval: 3000
    repeat: true
    running: root.popupOpen
    onTriggered: root.refresh()
  }

  onPopupOpenChanged: {
    if (popupOpen) { dragging = false; editing = false; skippedRefreshes = 0; refresh() }
    else cancelResetConfirm()
  }

  // omarchy-shell jmdco.indrop toggle | open | close
  IpcHandler {
    target: "jmdco.indrop"
    function open(): void { root.popupOpen = true }
    function close(): void { root.popupOpen = false }
    function toggle(): void { root.popupOpen = !root.popupOpen }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // Nerd Font md-cursor_default; size and color come from WidgetButton.
    text: "\u{F01C0}"
    tooltipText: strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.refresh()
      root.popupOpen = !root.popupOpen
    }
  }

  // Tooltip for controls inside the dropdown. The kit's built-in Button
  // tooltip (tooltipText) is centered on its control, so a long text on a
  // small control near the panel's left edge ran past the panel's right edge
  // and off the screen. This one uses the same styled PanelToolTip, but caps
  // its width to the panel's content (so the text wraps) and shifts it
  // sideways so it stays between the content's left and right edges. If there
  // is no room above the control inside the visible panel, it shows below.
  component ClampedToolTip: PanelToolTip {
    id: tip
    required property Item host
    property string tipText: ""
    readonly property bool hostHot: !!host && (host.hot === true || host.containsMouse === true)
    readonly property point hostPos: host ? host.mapToItem(column, 0, 0) : Qt.point(0, 0)

    text: tipText
    visible: tipText !== "" && hostHot && host.visible
    width: Math.min(implicitWidth, column.width)
    x: {
      var centered = (host ? host.width / 2 : 0) - width / 2
      var maxX = column.width - width - hostPos.x
      return Math.round(Math.max(-hostPos.x, Math.min(centered, maxX)))
    }
    y: {
      var above = -height - 3
      var topInView = hostPos.y - panelFlick.contentY
      if (topInView + above >= 0) return above
      if (host && topInView + host.height + 3 + height <= panelFlick.height) return host.height + 3
      // Neither side fits (panel shorter than the tooltip): stay on the side with more room.
      if (host && panelFlick.height - (topInView + host.height) > topInView) return host.height + 3
      return above
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component Dim: Text {
    textFormat: Text.PlainText
    color: Qt.darker(Commons.Color.popups.text, 1.5)
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
    wrapMode: Text.WordWrap
  }

  component SwitchRow: Item {
    id: sw
    property string label: ""
    property bool checked: false
    signal toggled()
    width: parent ? parent.width : 0
    implicitHeight: Math.max(swLabel.implicitHeight, swTrack.implicitHeight)
    Label {
      id: swLabel
      text: sw.label
      anchors.left: parent.left
      anchors.right: swTrack.left
      anchors.verticalCenter: parent.verticalCenter
    }
    Item {
      id: swTrack
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      readonly property color onColor: Commons.Color.accent
      readonly property int cursorPad: Style.space(3)
      readonly property bool rounded: Style.cornerRadius > 0
      readonly property int trackHeight: Math.max(22, Math.round(Style.spacing.controlHeight * 0.55))
      readonly property int trackWidth: Math.round(trackHeight * 1.9)
      readonly property int knobInset: Math.max(
        Math.ceil(Math.max(track.borderTop, 1)) + 1,
        Math.round((trackHeight - Math.round(trackHeight * 0.72)) / 2)
      )
      readonly property int knobSize: Math.max(4, trackHeight - knobInset * 2)
      implicitWidth: trackWidth + cursorPad * 2
      implicitHeight: trackHeight + cursorPad * 2

      BorderSurface {
        anchors.fill: parent
        visible: swMouse.containsMouse
        color: "transparent"
        radius: Style.cornerRadius
        borderSpec: Border.controlSpec("hover-cursor", Commons.Color.foreground, Commons.Color.accent)
      }

      BorderSurface {
        id: track
        width: swTrack.trackWidth
        height: swTrack.trackHeight
        anchors.centerIn: parent
        radius: swTrack.rounded ? height / 2 : 0
        color: sw.checked
          ? swTrack.onColor
          : Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent)
        borderSpec: sw.checked
          ? Border.flat(swTrack.onColor, Math.max(1, Border.top(Border.controlSpec("selected", Commons.Color.foreground, Commons.Color.accent))))
          : Border.flat(Util.alpha(Commons.Color.foreground, 0.35), Math.max(1, Border.top(Border.controlSpec("normal", Commons.Color.foreground, Commons.Color.accent))))

        Behavior on color { ColorAnimation { duration: Style.duration(120) } }

        Rectangle {
          width: swTrack.knobSize
          height: swTrack.knobSize
          radius: swTrack.rounded ? height / 2 : 0
          x: sw.checked ? track.width - width - swTrack.knobInset : swTrack.knobInset
          y: swTrack.knobInset
          color: sw.checked ? Commons.Color.background : Util.alpha(Commons.Color.foreground, 0.45)

          Behavior on x { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
          Behavior on color { ColorAnimation { duration: Style.duration(120) } }
        }
      }

      MouseArea {
        id: swMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: sw.toggled()
      }
    }
  }

  component SliderRow: Column {
    id: sr
    property string label: ""
    property real value: 0
    property real minimum: 0
    property real maximum: 1
    property real step: 0.05
    // Visual default on the scale. Both sliders use a multiplier with ×1.00 as the default.
    property real origin: 1
    property bool logarithmic: false
    property bool big: false
    property int tickCount: 9
    property string minLabel: strings.t("scale.slower")
    property string maxLabel: strings.t("scale.faster")
    property string note: ""
    signal moved(real v)
    signal released(real v)
    width: parent ? parent.width : 0
    spacing: Style.space(2)

    property bool editing: false
    property real displayNum: 0
    property bool animateDisplay: false
    readonly property string valueText: formatValue(displayNum)
    readonly property string sampleText: "×0.00"
    readonly property string originText: formatValue(origin)
    readonly property bool originInRange: origin >= minimum && origin <= maximum
    readonly property real originFrac: {
      if (sr.logarithmic) {
        var lo = Math.log(Math.max(sr.minimum, 0.001))
        var hi = Math.log(Math.max(sr.maximum, 0.001))
        var mid = Math.log(Math.max(sr.origin, 0.001))
        return Math.max(0, Math.min(1, (mid - lo) / Math.max(0.0001, hi - lo)))
      }
      var span = Math.max(0.0001, sr.maximum - sr.minimum)
      return Math.max(0, Math.min(1, (sr.origin - sr.minimum) / span))
    }
    // Fraction of track width. Both sliders use this same positional zone
    // so the log-scale scroll slider feels like the linear pointer slider.
    property real snapZone: 0.03
    readonly property bool atDefault: Math.abs((Number(sr.displayNum) || 0) - sr.origin) < 0.005

    function formatValue(v) {
      var n = Math.round((Number(v) || 0) * 100) / 100
      return "×" + Commons.I18n.formatNumber(n, 2)
    }

    function toSlider(v) {
      if (!sr.logarithmic) return v
      return Math.log(Math.max(Number(v) || sr.minimum, 0.001))
    }
    function fromSlider(v) {
      if (!sr.logarithmic) return v
      return Math.exp(v)
    }

    function sliderFrac(v) {
      var lo = sr.toSlider(sr.minimum)
      var hi = sr.toSlider(sr.maximum)
      return (v - lo) / Math.max(0.0001, hi - lo)
    }

    // Snap a dragged slider position to the default when it is close in
    // track space. Typed values must not go through this.
    function snapDrag(sliderValue) {
      if (sr.originInRange && Math.abs(sr.sliderFrac(sliderValue) - sr.originFrac) <= sr.snapZone)
        return sr.snap(sr.origin)
      return sr.snap(sr.fromSlider(sliderValue))
    }

    function parseValue(s) {
      var t = String(s).trim()
      t = t.replace(/^[×xX+]/, "")
      t = t.replace(/[×xX]$/, "")
      t = t.replace(",", ".")
      if (t === "") return NaN
      var n = Number(t)
      return isFinite(n) ? n : NaN
    }

    function snap(v) {
      var n = Math.round(v * 100) / 100
      if (n < sr.minimum) n = sr.minimum
      if (n > sr.maximum) n = sr.maximum
      return Math.round(n * 100) / 100
    }

    function commitTyped() {
      var n = parseValue(editField.text)
      sr.editing = false
      root.editing = false
      if (!isFinite(n)) return
      n = snap(n)
      sr.animateDisplay = true
      sr.displayNum = n
      sr.moved(n)
      sr.released(n)
    }

    function cancelTyped() {
      sr.editing = false
      root.editing = false
      editField.text = formatValue(sr.displayNum)
    }

    function beginEdit() {
      editField.text = formatValue(sr.displayNum)
      sr.editing = true
      root.editing = true
      Qt.callLater(function() {
        editField.forceActiveFocus()
        editField.selectAll()
      })
    }

    Component.onCompleted: {
      displayNum = value
      animateDisplay = true
    }
    onValueChanged: {
      if (!slider.dragging && !sr.editing) displayNum = value
    }

    Behavior on displayNum {
      enabled: sr.animateDisplay
      NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic }
    }

    Item {
      width: parent.width
      implicitHeight: Math.max(srLabel.implicitHeight, valueBox.implicitHeight)
      Label {
        id: srLabel
        text: sr.label
        font.bold: sr.big
        font.pixelSize: sr.big ? Style.font.subtitle : Style.font.body
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: valueBox.left
        anchors.rightMargin: Style.space(8)
      }
      Item {
        id: valueBox
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        implicitWidth: Math.max(sampleLabel.implicitWidth, roller.implicitWidth, editField.implicitWidth)
        implicitHeight: Math.max(roller.implicitHeight, sr.editing ? editField.implicitHeight : 0)

        Label {
          id: sampleLabel
          visible: false
          text: sr.sampleText
          font.pixelSize: sr.big ? Style.font.subtitle : Style.font.body
          font.bold: sr.big
        }

        Label {
          id: roller
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          visible: !sr.editing
          text: sr.valueText
          color: sr.atDefault ? Commons.Color.accent : Commons.Color.popups.text
          font.pixelSize: sr.big ? Style.font.subtitle : Style.font.body
          font.bold: sr.big || sr.atDefault
          Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
        }

        MouseArea {
          id: rollerHover
          anchors.fill: roller
          anchors.margins: -Style.space(4)
          visible: !sr.editing
          cursorShape: Qt.PointingHandCursor
          hoverEnabled: true
          onClicked: sr.beginEdit()
          ClampedToolTip { host: rollerHover; tipText: rollerHover.containsMouse && !sr.editing ? strings.t("value.editHint") : "" }
        }

        TextField {
          id: editField
          visible: sr.editing
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          width: Math.max(implicitWidth, sampleLabel.implicitWidth + Style.space(12))
          font.pixelSize: sr.big ? Style.font.subtitle : Style.font.body
          horizontalAlignment: Text.AlignRight
          verticalPadding: Style.space(2)
          horizontalPadding: Style.space(6)
          inputMethodHints: Qt.ImhFormattedNumbersOnly
          onAccepted: sr.commitTyped()
          Keys.onEscapePressed: function(event) { event.accepted = true; sr.cancelTyped() }
          onActiveFocusChanged: if (sr.editing && !activeFocus) sr.commitTyped()
        }
      }
    }

    Item {
      id: sliderBox
      width: parent.width
      implicitHeight: slider.implicitHeight + endLabels.implicitHeight + Style.space(2)

      PanelSlider {
        id: slider
        width: parent.width
        bar: root.bar
        value: sr.toSlider(sr.value)
        minimum: sr.toSlider(sr.minimum)
        maximum: sr.toSlider(sr.maximum)
        step: sr.logarithmic ? (sr.toSlider(sr.maximum) - sr.toSlider(sr.minimum)) / 100 : sr.step
        tickCount: sr.tickCount
        onDraggingChanged: root.dragging = dragging
        onMoved: function(v) {
          var shown = sr.snapDrag(v)
          // Pull the knob onto the default mark too, so the snap is felt,
          // not just shown in the number.
          slider.liveValue = sr.toSlider(shown)
          sr.displayNum = shown
          sr.moved(shown)
        }
        onReleased: function(v) {
          var shown = sr.snapDrag(v)
          sr.displayNum = shown
          sr.released(shown)
        }
      }

      // Default/base mark in the accent color, taller than the even tick
      // scale. Split above and below the knob so the knob never covers it.
      Item {
        id: originMark
        visible: sr.originInRange
        width: Math.max(2, Style.space(sr.atDefault ? 3 : 2))
        height: slider.knobSize + Style.space(12)
        anchors.verticalCenter: slider.verticalCenter
        x: {
          var frac = sr.originFrac
          if (LayoutMirroring.enabled) frac = 1 - frac
          var pad = slider.knobSize / 2
          return pad + frac * (slider.width - slider.knobSize) - width / 2
        }
        readonly property real cap: Math.max(Style.space(6), (height - slider.knobSize) / 2 - 1)
        Behavior on width { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
        Rectangle {
          width: parent.width
          height: originMark.cap
          anchors.top: parent.top
          radius: 1
          color: Commons.Color.accent
          opacity: sr.atDefault ? 1 : 0.9
          Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
        }
        Rectangle {
          width: parent.width
          height: originMark.cap
          anchors.bottom: parent.bottom
          radius: 1
          color: Commons.Color.accent
          opacity: sr.atDefault ? 1 : 0.9
          Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
        }
      }

      Item {
        id: endLabels
        anchors.top: slider.bottom
        anchors.topMargin: Style.space(-2)
        width: parent.width
        implicitHeight: Math.max(minLbl.implicitHeight, originLbl.implicitHeight, maxLbl.implicitHeight)

        Dim {
          id: minLbl
          text: sr.minLabel
          x: slider.knobSize / 2
          width: Math.min(implicitWidth, parent.width * 0.4)
        }
        Dim {
          id: originLbl
          visible: sr.originInRange
          text: sr.originText
          font.bold: true
          color: Commons.Color.accent
          // Keep the label under the mark when there is room; otherwise
          // slide it just inside the end labels so it doesn't write over them.
          x: {
            var frac = sr.originFrac
            if (LayoutMirroring.enabled) frac = 1 - frac
            var pad = slider.knobSize / 2
            var desired = pad + frac * (parent.width - slider.knobSize) - width / 2
            var left = minLbl.x + minLbl.width + Style.space(6)
            var right = maxLbl.x - width - Style.space(6)
            if (right < left) return desired
            return Math.max(left, Math.min(right, desired))
          }
        }
        Dim {
          id: maxLbl
          text: sr.maxLabel
          anchors.right: parent.right
          anchors.rightMargin: slider.knobSize / 2
          width: Math.min(implicitWidth, parent.width * 0.4)
          horizontalAlignment: Text.AlignRight
        }
      }
    }

    Dim {
      width: parent.width
      visible: sr.note !== ""
      text: sr.note
      wrapMode: Text.WordWrap
    }
  }

  component ChoiceRow: Column {
    id: cr
    property string label: ""
    property var options: []
    property string value: ""
    signal picked(string v)
    width: parent ? parent.width : 0
    spacing: Style.space(4)
    Label { text: cr.label; width: parent.width }
    ButtonGroup {
      options: cr.options
      value: cr.value
      fontSize: Style.font.caption
      spacing: Style.space(4)
      focusable: false
      onChanged: function(v) { cr.picked(v) }
    }
  }

  component SectionBox: BorderSurface {
    id: sbox
    default property alias content: inner.data
    property real pad: Style.space(10)
    width: parent ? parent.width : 0
    implicitHeight: inner.implicitHeight + pad * 2
    radius: Style.cornerRadius
    color: Util.alpha(Commons.Color.foreground, 0.04)
    borderSpec: Border.flat(Util.alpha(Commons.Color.foreground, 0.14), 1)
    Column {
      id: inner
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: sbox.pad
      spacing: Style.space(8)
    }
  }

  component DeviceCard: Column {
    id: card
    required property var modelData
    readonly property var dev: modelData
    required property int index
    readonly property var v: dev.values || {}
    readonly property bool open: true
    function has(key) { return (dev.settings || []).indexOf(key) >= 0 }
    width: parent ? parent.width : 0
    spacing: Style.space(8)

    PanelSeparator { width: parent.width; visible: card.index > 0 }

    SectionBox {
      Item {
        width: parent.width
        implicitHeight: headCol.implicitHeight
        Column {
          id: headCol
          anchors.left: parent.left
          anchors.right: batteryBox.left
          anchors.rightMargin: Style.space(8)
          spacing: Style.space(1)
          Label { text: card.dev.name; font.bold: true; font.pixelSize: Style.font.subtitle; width: parent.width }
          Item { width: 1; height: Style.space(7) }  // gap between the name line and the description
          Dim { text: root.kindLabel(card.dev) + "  ·  " + root.capsLabel(card.dev); width: parent.width }
        }
        Row {
          id: batteryBox
          anchors.right: parent.right
          anchors.top: parent.top
          spacing: Style.space(4)
          visible: root.batteryText(card.dev) !== ""
          width: visible ? implicitWidth : 0
          readonly property bool low: !!card.dev.battery && ((card.dev.battery.percent !== null && card.dev.battery.percent !== undefined && card.dev.battery.percent <= 20) || /^(low|critical)$/i.test(card.dev.battery.level || ""))
          Label {
            text: root.batteryIcon(card.dev)
            font.pixelSize: Style.font.subtitle
            color: batteryBox.low && Commons.Color.urgent !== undefined ? Commons.Color.urgent : Commons.Color.popups.text
            anchors.verticalCenter: parent.verticalCenter
          }
          Label {
            text: root.batteryText(card.dev)
            font.bold: true
            font.pixelSize: Style.font.subtitle
            color: batteryBox.low && Commons.Color.urgent !== undefined ? Commons.Color.urgent : Commons.Color.popups.text
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }

      Dim {
        width: parent.width
        visible: !!card.dev.asleep
        text: strings.t("asleep.note")
      }

      Dim {
        width: parent.width
        visible: card.dev.role !== "pointer"
        text: strings.t("keyboardPointer.note")
      }
    }

    // Pointer speed and acceleration.
    SectionBox {
      SliderRow {
        big: true
        origin: 1
        label: strings.t("setting.sensitivity")
        value: root.sensitivityShown(card.v.sensitivity)
        minimum: 0
        maximum: 2
        step: 0.05
        onMoved: function(x) { root.setValue(card.dev.id, "sensitivity", root.shownToSensitivity(x)) }
        onReleased: function(x) { root.setValue(card.dev.id, "sensitivity", root.shownToSensitivity(x)) }
      }

      ChoiceRow {
        visible: card.has("accel_profile")
        label: strings.t("setting.accel_profile")
        value: card.v.accel_profile || "default"
        options: [
          { value: "default", label: strings.t("accel.default") },
          { value: "adaptive", label: strings.t("accel.adaptive") },
          { value: "flat", label: strings.t("accel.flat") }
        ]
        onPicked: function(x) {
          if (x === "default") root.resetKeys(card.dev.id, "accel_profile")
          else root.setValue(card.dev.id, "accel_profile", x)
        }
      }
    }

    // Scrolling.
    SectionBox {
      visible: card.open && (
        card.has("scroll_factor") ||
        card.has("natural_scroll") ||
        (card.has("scroll_button") && !(card.dev.caps && card.dev.caps.verticalWheel))
      )

      SliderRow {
        visible: card.has("scroll_factor")
        logarithmic: true
        origin: 1
        minimum: 0.25
        maximum: 4
        step: 0.05
        note: card.dev.kind === "touchpad" ? strings.t("setting.scroll_factor.hint") : ""
        label: strings.t("setting.scroll_factor")
        value: root.scrollShown(card.dev)
        onMoved: function(x) { root.setValue(card.dev.id, "scroll_factor", root.shownToScroll(x, card.dev)) }
        onReleased: function(x) { root.setValue(card.dev.id, "scroll_factor", root.shownToScroll(x, card.dev)) }
      }

      SwitchRow {
        visible: card.has("natural_scroll")
        label: strings.t("setting.natural_scroll")
        checked: !!card.v.natural_scroll
        onToggled: root.setValue(card.dev.id, "natural_scroll", !card.v.natural_scroll)
      }

      ChoiceRow {
        // Only for wheel-less pointers (trackballs and the like).
        visible: card.has("scroll_button") && !(card.dev.caps && card.dev.caps.verticalWheel)
        label: strings.t("setting.scroll_button")
        value: card.v.scroll_method === "on_button_down" && card.v.scroll_button ? String(card.v.scroll_button) : "off"
        options: [{ value: "off", label: strings.t("scrollButton.off") }].concat((card.dev.scrollButtons || []).map(function(b) {
          return { value: String(b.code), label: strings.t("button." + b.label.toLowerCase().replace(/ /g, "")) }
        }))
        onPicked: function(x) {
          if (x === "off") root.resetKeys(card.dev.id, "scroll_method,scroll_button")
          else { root.setValue(card.dev.id, "scroll_method", "on_button_down"); root.setValue(card.dev.id, "scroll_button", Number(x)) }
        }
      }
    }

    // Tapping & buttons.
    SectionBox {
      visible: card.open && (
        card.has("tap_to_click") ||
        card.has("tap_and_drag") ||
        card.has("clickfinger_behavior") ||
        card.has("disable_while_typing") ||
        card.has("middle_button_emulation") ||
        card.has("left_handed") ||
        card.has("drag_lock")
      )

      SwitchRow {
        visible: card.has("tap_to_click")
        label: strings.t("setting.tap_to_click")
        checked: !!card.v.tap_to_click
        onToggled: root.setValue(card.dev.id, "tap_to_click", !card.v.tap_to_click)
      }
      SwitchRow {
        visible: card.has("tap_and_drag")
        label: strings.t("setting.tap_and_drag")
        checked: !!card.v.tap_and_drag
        onToggled: root.setValue(card.dev.id, "tap_and_drag", !card.v.tap_and_drag)
      }
      SwitchRow {
        visible: card.has("clickfinger_behavior")
        label: strings.t("setting.clickfinger_behavior")
        checked: !!card.v.clickfinger_behavior
        onToggled: root.setValue(card.dev.id, "clickfinger_behavior", !card.v.clickfinger_behavior)
      }
      SwitchRow {
        visible: card.has("disable_while_typing")
        label: strings.t("setting.disable_while_typing")
        checked: !!card.v.disable_while_typing
        onToggled: root.setValue(card.dev.id, "disable_while_typing", !card.v.disable_while_typing)
      }
      SwitchRow {
        visible: card.has("middle_button_emulation")
        label: strings.t("setting.middle_button_emulation")
        checked: !!card.v.middle_button_emulation
        onToggled: root.setValue(card.dev.id, "middle_button_emulation", !card.v.middle_button_emulation)
      }
      SwitchRow {
        visible: card.has("left_handed")
        label: strings.t("setting.left_handed")
        checked: !!card.v.left_handed
        onToggled: root.setValue(card.dev.id, "left_handed", !card.v.left_handed)
      }

      ChoiceRow {
        visible: card.has("drag_lock")
        label: strings.t("setting.drag_lock")
        value: String(card.v.drag_lock || 0)
        options: [
          { value: "0", label: strings.t("dragLock.off") },
          { value: "1", label: strings.t("dragLock.timeout") },
          { value: "2", label: strings.t("dragLock.sticky") }
        ]
        onPicked: function(x) { root.setValue(card.dev.id, "drag_lock", Number(x)) }
      }
    }

    // Opt-in behavior-driven trackpad tuning (one change per pass, judged by the next).
    SectionBox {
      id: tuneBox
      visible: card.open && card.dev.kind === "touchpad"
      readonly property bool tuneEnabled: !!(root.autotune && root.autotune.enabled)
      readonly property bool autoOn: !!(root.autotune && root.autotune.autoApply)
      readonly property string accessState: String((root.autotune && root.autotune.access) || "unknown")
      readonly property var devTune: (root.autotune && root.autotune.devices && root.autotune.devices[card.dev.id]) || null
      readonly property var tuneChanges: (devTune && devTune.changes) || []
      readonly property var tuneEvidence: (devTune && devTune.evidence) || ({})
      readonly property var autoNote: (devTune && devTune.autoNote) || null

      SwitchRow {
        label: strings.t("autotune.enable")
        checked: tuneBox.tuneEnabled
        onToggled: root.runAutotune([tuneBox.tuneEnabled ? "disable" : "enable"])
      }

      Dim {
        width: parent.width
        visible: !tuneBox.tuneEnabled
        text: strings.t("autotune.enableHint")
      }

      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: tuneBox.tuneEnabled && tuneBox.accessState === "denied"
        Dim { width: parent.width; text: strings.t("autotune.accessNeeded") }
        Button {
          text: strings.t("autotune.grantAccess")
          bordered: true
          fontSize: Style.font.caption
          onClicked: root.runAutotune(["grant-access"])
        }
      }

      SwitchRow {
        visible: tuneBox.tuneEnabled && tuneBox.accessState !== "denied"
        label: strings.t("autotune.autoApply")
        checked: tuneBox.autoOn
        onToggled: root.runAutotune([tuneBox.autoOn ? "auto-off" : "auto-on"])
      }

      Dim {
        width: parent.width
        visible: tuneBox.tuneEnabled && tuneBox.accessState !== "denied" && !tuneBox.autoNote && tuneBox.tuneChanges.length === 0
        text: {
          if (!tuneBox.devTune || tuneBox.devTune.verdict === "collecting") {
            return strings.t("autotune.collecting")
              .arg(tuneBox.tuneEvidence.moves || 0).arg(200)
              .arg(tuneBox.tuneEvidence.scrolls || 0).arg(40)
          }
          if (tuneBox.devTune.verdict === "watching" && tuneBox.devTune.previous)
            return strings.t("autotune.watching").arg(tuneBox.devTune.previous.reason || "")
          return strings.t("autotune.healthy")
            .arg(tuneBox.tuneEvidence.moves || 0)
            .arg(tuneBox.tuneEvidence.scrolls || 0)
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: tuneBox.tuneEnabled && !!tuneBox.autoNote
        Label {
          width: parent.width
          font.bold: true
          color: Commons.Color.accent
          text: tuneBox.autoNote ? strings.t("autotune.autoBanner").arg(tuneBox.autoNote.summary || "") : ""
        }
        Dim {
          width: parent.width
          visible: !!(tuneBox.autoNote && tuneBox.autoNote.reason)
          text: tuneBox.autoNote ? String(tuneBox.autoNote.reason || "") : ""
        }
        Row {
          spacing: Style.space(6)
          Button {
            text: strings.t("autotune.undo")
            bordered: true
            fontSize: Style.font.caption
            onClicked: root.runAutotune(["undo", card.dev.id])
          }
          Button {
            text: strings.t("autotune.ok")
            fontSize: Style.font.caption
            onClicked: root.runAutotune(["dismiss", card.dev.id])
          }
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: tuneBox.tuneEnabled && tuneBox.tuneChanges.length > 0
        Label {
          width: parent.width
          font.bold: true
          text: tuneBox.devTune
            ? strings.t(tuneBox.devTune.verdict === "undo" ? "autotune.undoSuggested" : "autotune.ready").arg(tuneBox.devTune.summary || "")
            : ""
        }
        Dim {
          width: parent.width
          text: tuneBox.tuneChanges.length > 0 ? String(tuneBox.tuneChanges[0].reason || "") : ""
        }
        Row {
          spacing: Style.space(6)
          Button {
            text: strings.t(tuneBox.devTune && tuneBox.devTune.verdict === "undo" ? "autotune.undo" : "autotune.apply")
            bordered: true
            fontSize: Style.font.caption
            onClicked: root.runAutotune(["apply", card.dev.id])
          }
          Button {
            visible: !!(tuneBox.devTune && tuneBox.devTune.verdict === "undo")
            text: strings.t("autotune.keep")
            fontSize: Style.font.caption
            onClicked: root.runAutotune(["keep", card.dev.id])
          }
        }
      }
    }

    Dim {
      width: parent.width
      visible: card.open && card.dev.kind !== "touchpad" && (card.dev.caps.buttonCount > 3 || card.dev.caps.keyboardInterface)
      text: strings.t("note.remap")
    }

    Dim {
      width: parent.width
      visible: card.open && card.dev.kind === "mouse" && card.dev.role === "pointer"
      text: strings.t("note.dpi")
    }

    Button {
      visible: card.open && (card.dev.overridden || []).length > 0 && root.resetConfirmId !== card.dev.id
      text: strings.t("action.reset")
      fontSize: Style.font.caption
      onClicked: root.armResetConfirm(card.dev.id)
    }

    // First click only asks; Yes runs the reset, Cancel or 5 s of no answer
    // puts the button back.
    Row {
      spacing: Style.space(6)
      visible: card.open && (card.dev.overridden || []).length > 0 && root.resetConfirmId === card.dev.id
      Label {
        anchors.verticalCenter: parent.verticalCenter
        text: strings.t("reset.confirm")
      }
      Button {
        id: resetYesButton
        text: strings.t("reset.yes")
        // Destructive look: the kit's "urgent" color, as ConfirmDialog uses it.
        foreground: Commons.Color.urgent
        bordered: true
        fontSize: Style.font.caption
        onClicked: {
          var devId = card.dev.id
          root.cancelResetConfirm()
          root.resetKeys(devId, "")
        }
      }
      Button {
        text: strings.t("reset.cancel")
        fontSize: Style.font.caption
        onClicked: root.cancelResetConfirm()
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(360))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Flickable {
      id: panelFlick
      anchors.fill: parent
      contentWidth: width
      contentHeight: column.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      interactive: !root.dragging && !root.editing

      Column {
        id: column
        width: parent.width
        spacing: Style.space(10)

        Item {
          width: parent.width
          implicitHeight: titleText.implicitHeight
          Label {
            id: titleText
            text: strings.t("title")
            font.bold: true
            font.pixelSize: Style.font.subtitle
            anchors.left: parent.left
          }
          Dim {
            anchors.right: parent.right
            anchors.verticalCenter: titleText.verticalCenter
            text: strings.t("subtitle")
          }
        }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: root.loaded && !root.persisting
          Dim { width: parent.width; text: strings.t("persist.missing") }
          Button {
            text: strings.t("persist.enable")
            bordered: true
            fontSize: Style.font.caption
            onClicked: root.installLoader()
          }
        }

        // Optional Solaar: exact Logitech battery now, Logitech button options later.
        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: root.loaded && root.logitech && !root.solaarInstalled && !root.solaarDismissed
          Label { width: parent.width; text: strings.t("solaar.title"); font.bold: true }
          Dim { width: parent.width; text: strings.t("solaar.why") }
          Row {
            spacing: Style.space(6)
            Button {
              id: solaarInstallButton
              text: strings.t("solaar.install")
              ClampedToolTip { host: solaarInstallButton; tipText: strings.t("solaar.tooltip") }
              bordered: true
              fontSize: Style.font.caption
              onClicked: root.solaarAction("solaar-install")
            }
            Button {
              text: strings.t("solaar.notNow")
              fontSize: Style.font.caption
              onClicked: root.solaarAction("solaar-dismiss")
            }
          }
        }

        Dim {
          width: parent.width
          visible: root.errorText !== ""
          text: strings.t("error.prefix").arg(root.errorText)
          color: Commons.Color.urgent !== undefined ? Commons.Color.urgent : Commons.Color.popups.text
        }

        Dim {
          width: parent.width
          visible: !root.loaded
          text: strings.t("loading")
        }

        Dim {
          width: parent.width
          visible: root.loaded && root.tabDevices.length === 0
          text: strings.t("empty")
        }

        // Device tabs wrap onto more lines instead of crowding one row.
        Flow {
          width: parent.width
          spacing: Style.space(4)
          visible: root.tabDevices.length > 1
          Repeater {
            model: root.tabOptions
            delegate: Button {
              id: tabButton
              required property var modelData
              readonly property string selectedValue: root.currentDevice ? root.currentDevice.id : ""
              text: modelData.label
              iconText: modelData.icon || ""
              iconSize: Style.font.caption  // keeps icon tabs the same height as text-only tabs
              ClampedToolTip { host: tabButton; tipText: modelData.tooltip || "" }
              selected: modelData.value === selectedValue
              bordered: true
              foreground: Commons.Color.foreground
              background: Commons.Color.background
              accent: Commons.Color.accent
              fontSize: Style.font.caption
              onClicked: root.selectedId = modelData.value
            }
          }
        }

        Repeater {
          model: root.currentDevice ? [root.currentDevice] : []
          delegate: DeviceCard {}
        }

        Button {
          id: solaarLaterButton
          visible: root.loaded && root.logitech && !root.solaarInstalled && root.solaarDismissed
          text: strings.t("solaar.later")
          ClampedToolTip { host: solaarLaterButton; tipText: strings.t("solaar.tooltip") }
          fontSize: Style.font.caption
          onClicked: root.solaarAction("solaar-install")
        }

        Button {
          id: kbToggleButton
          visible: root.loaded && root.keyboardPointers.length > 0
          text: strings.t(root.showKeyboardPointers ? "kbToggle.hide" : "kbToggle.show")
          ClampedToolTip { host: kbToggleButton; tipText: strings.t("kbToggle.tooltip") }
          fontSize: Style.font.caption
          onClicked: root.setKeyboardPointers(!root.showKeyboardPointers)
        }

        Button {
          id: reportButton
          visible: root.loaded
          text: strings.t("report.link")
          fontSize: Style.font.caption
          onClicked: root.reportIssue()
          ClampedToolTip { host: reportButton; tipText: strings.t("report.tooltip") }
        }
      }
    }
  }
}
