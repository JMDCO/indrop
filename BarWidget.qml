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

  property bool popupOpen: false
  property var devices: []
  property var addonsInstalled: []
  property var addonsAvailable: []
  property var addonsCache: ({ count: 0, bytes: 0 })
  property var addonSlots: []
  property bool addonsView: false
  property var addonQueue: []
  property bool persisting: true
  property bool loaderOutdated: false
  property bool logitech: false
  property bool solaarInstalled: true
  property bool solaarDismissed: false
  property bool loaded: false
  property string errorText: ""
  property bool actionErrorActive: false
  property bool showKeyboardPointers: false
  property var snapSliders: ({})
  property int snapRevision: 0
  property var snapQueue: []
  property bool dragging: false
  property int editingCount: 0
  property var activeEditor: null
  property var sliderRows: []

  function finishEditing(allowCommit) {
    if (root.activeEditor) root.activeEditor.finishEdit(allowCommit)
  }
  readonly property bool editing: editingCount > 0
  property int skippedRefreshes: 0
  property var solaarQueue: []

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
  // Short tab label: drop the vendor (first word, multi-word brand, or "Name Inc.") so tabs fit.
  function tabLabel(d) {
    var n = String(d.name || "").trim()
    var m = n.match(/^\S+\s+(Inc\.?|Corp\.?|Ltd\.?|Co\.?)\s+(.+)$/)
    if (m) return m[2]
    var w = n.split(/\s+/)
    while (w.length > 2 && w[0].toLowerCase() === w[1].toLowerCase()) w.shift()
    // Drop known multi-word brands before single-word brands so we never leave
    // fragments like "Master MM711" or "Microelectronics ELAN030D...".
    var multiBrands = [
      ["cooler", "master"],
      ["elan", "microelectronics"],
      ["pixart", "imaging"]
    ]
    var strippedMulti = false
    for (var i = 0; i < multiBrands.length; i++) {
      var mb = multiBrands[i]
      if (w.length > mb.length && w[0].toLowerCase() === mb[0] && w[1].toLowerCase() === mb[1]) {
        w.splice(0, mb.length)
        strippedMulti = true
        break
      }
    }
    // Only drop a leading brand name; "MX Master" must keep its "MX".
    var brands = ["logitech", "apple", "keychron", "razer", "microsoft", "corsair", "steelseries", "kensington",
                  "elecom", "hp", "dell", "lenovo", "asus", "glorious", "zowie", "pulsar", "lamzu", "ploopy",
                  "synaptics", "elan", "wacom", "8bitdo", "hyperx", "roccat", "redragon", "nulea"]
    if (!strippedMulti && w.length > 1 && brands.indexOf(w[0].toLowerCase()) >= 0) w.shift()
    // Bluetooth HID names often end in a redundant "Mouse" ("MX Master 3S M Mouse").
    if (w.length > 2 && /^mouse$/i.test(w[w.length - 1])) w.pop()
    return w.join(" ")
  }
  readonly property var tabOptions: tabDevices.map(function(d) { return { value: d.id, label: d.asleep ? strings.t("tab.asleep").arg(tabLabel(d)) : tabLabel(d), icon: d.role === "pointer" ? "" : "\u{F030C}", tooltip: d.role === "pointer" ? d.name : strings.t("keyboardPointer.tooltip").arg(d.name) } })

  // Omarchy 4.x panel contract (Bar.findPanelWidget requires opened/open/close).
  readonly property bool opened: popupOpen
  function open() { popupOpen = true }
  function close() { popupOpen = false }
  function toggle() { popupOpen = !popupOpen }

  function deviceById(devId) {
    for (var i = 0; i < devices.length; i++)
      if (devices[i].id === devId) return devices[i]
    return null
  }

  function ipcTarget() {
    if (root.bar && typeof root.bar.findPanelWidget === "function") {
      var w = root.bar.findPanelWidget(root.moduleName)
      if (w) return w
    }
    return root
  }

  function ipcOpen() {
    var w = ipcTarget()
    if (w && typeof w.open === "function") w.open()
    else root.open()
  }

  function ipcClose() {
    if (typeof root.broadcast === "function") root.broadcast("close")
    else root.close()
  }

  function ipcToggle() {
    var items = (root.bar && typeof root.bar.moduleWidgets === "function")
      ? root.bar.moduleWidgets(root.moduleName) : [root]
    for (var i = 0; i < items.length; i++) {
      if (items[i] && items[i].opened === true) { ipcClose(); return }
    }
    ipcOpen()
  }

  function refresh() {
    if (!listProc.running) {
      listProc.snapRevisionAtStart = root.snapRevision
      listProc.running = true
    }
  }

  function localSet(devId, key, value) {
    var list = devices.slice()
    for (var i = 0; i < list.length; i++) {
      if (list[i].id === devId) {
        var d = Object.assign({}, list[i])
        d.values = Object.assign({}, d.values)
        d.values[key] = value
        var ov = (d.overridden || []).slice()
        if (ov.indexOf(key) < 0) ov.push(key)
        d.overridden = ov
        list[i] = d
      }
    }
    devices = list
  }

  function setValue(devId, key, value) {
    // While a slider is held, the slider itself shows the value; rebuilding
    // the device list mid-drag is unnecessary.
    if (!dragging) localSet(devId, key, value)
    var tag = devId + "|" + key
    var p = Object.assign({}, pending)
    p[tag] = { op: "set", id: devId, key: key, value: String(value) }
    pending = p
    // Always move updated tag to the tail so a newer set never runs ahead of a queued reset.
    pendingOrder = pendingOrder.filter(function(t) { return t !== tag }).concat([tag])
    pump()
  }

  function resetKeys(devId, keys) {
    var keyList = keys ? String(keys).split(",") : null
    var p = Object.assign({}, pending)
    var order = pendingOrder.filter(function(t) {
      var job = p[t]
      if (!job || job.op !== "set" || job.id !== devId) return true
      if (!keyList || keyList.indexOf(job.key) >= 0) {
        delete p[t]
        return false
      }
      return true
    })
    var tag = devId + "|reset|" + keys
    p[tag] = { op: "reset", id: devId, key: keys }
    pending = p
    pendingOrder = order.filter(function(t) { return t !== tag }).concat([tag])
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
    else if (job.op === "install-hypr") actionProc.command = [backend, "install-hypr"]
    else if (job.key) actionProc.command = [backend, "reset", job.id, job.key]
    else actionProc.command = [backend, "reset", job.id]
    actionProc.needsRefresh = job.op === "reset" || job.op === "install-hypr"
    actionProc.running = true
  }

  function installLoader() {
    var tag = "|install-hypr"
    var p = Object.assign({}, pending)
    p[tag] = { op: "install-hypr" }
    pending = p
    pendingOrder = pendingOrder.filter(function(t) { return t !== tag }).concat([tag])
    pump()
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
    var raw = d && d.values ? d.values.scroll_factor : null
    var cur = (raw === null || raw === undefined) ? NaN : Number(raw)
    if (!isFinite(cur) || cur <= 0) cur = def
    return cur / def
  }
  function scrollMin(d) {
    var def = root.scrollDefault(d)
    return Math.min(1, Math.max(0.25, Math.ceil((0.05 / def) * 100) / 100))
  }
  function scrollMax(d) {
    var def = root.scrollDefault(d)
    return Math.max(1, Math.min(4, Math.floor((5 / def) * 100) / 100))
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
        actionErrorActive = true
        // The device list is probably stale (device swapped or unplugged): reload it now,
        // keeping errorText visible until the user makes a successful change or reopens the card.
        Qt.callLater(refresh)
      } else if (r && r.ok === true) {
        errorText = ""
        actionErrorActive = false
      } else {
        errorText = strings.t("error.backend")
        actionErrorActive = true
      }
    } catch (e) {
      errorText = strings.t("error.backend")
      actionErrorActive = true
    }
  }

  Process {
    id: listProc
    property int snapRevisionAtStart: 0
    command: [root.backend, "list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (actionProc.running || root.pendingOrder.length > 0) return
        // Never rebuild the device list while a slider is held or a value is
        // being typed, however long it takes. Clearing root.dragging here made
        // the Flickable interactive again mid-drag, so a slow drag that drifted
        // vertically was stolen by the Flickable and the knob dropped back.
        // A drag or edit whose control is destroyed is cleared by SliderRow's
        // Component.onDestruction, and reopening the popup resets both.
        if (root.dragging || root.editing) return
        root.skippedRefreshes = 0
        try {
          var r = JSON.parse(text)
          if (!r.ok) { root.errorText = String(r.error || "").slice(0, 200); return }
          root.devices = (r.devices || []).slice(0, 32)
          if (!root.actionErrorActive) root.errorText = ""
          root.persisting = !!r.persisting
          root.loaderOutdated = !!r.loaderOutdated
          root.logitech = !!r.logitech
          root.solaarInstalled = !!r.solaar
          root.solaarDismissed = !!r.solaarPromptDismissed
          root.showKeyboardPointers = !!r.showKeyboardPointers
          // Keep an optimistic toggle if this list was read before it was saved.
          if (!snapProc.running && root.snapQueue.length === 0) {
            if (listProc.snapRevisionAtStart === root.snapRevision)
              root.snapSliders = r.snapSliders || ({})
            else
              Qt.callLater(root.refresh)
          }
          root.applyAddonsPayload(r.addons)
          root.loaded = true
        } catch (e) {
          root.errorText = strings.t("error.backend")
        }
      }
    }
  }

  Process {
    id: solaarProc
    onExited: {
      if (root.solaarQueue.length > 0) Qt.callLater(root.pumpSolaar)
      else Qt.callLater(root.refresh)
    }
  }

  function pumpSolaar() {
    if (solaarProc.running || solaarQueue.length === 0) return
    var nextCmd = solaarQueue[0]
    solaarQueue = solaarQueue.slice(1)
    solaarProc.command = nextCmd
    solaarProc.running = true
  }

  function applyAddonsPayload(ad) {
    var inst = (ad && ad.installed) || []
    var avail = (ad && ad.available) || []
    root.addonsInstalled = inst
    root.addonsAvailable = avail
    root.addonsCache = (ad && ad.cache) || ({ count: 0, bytes: 0 })
    var nextSlots = []
    for (var i = 0; i < inst.length; i++) {
      if (inst[i].type !== "companion" && inst[i].enabled && inst[i].cardQmlPath) {
        nextSlots.push({
          id: inst[i].id,
          deviceKinds: inst[i].deviceKinds || [],
          cardQmlPath: inst[i].cardQmlPath
        })
      }
    }
    if (JSON.stringify(nextSlots) !== JSON.stringify(root.addonSlots))
      root.addonSlots = nextSlots
  }

  function formatCacheBytes(b) {
    var n = Number(b || 0)
    if (n >= 1048576) return (n / 1048576).toFixed(1) + " MB"
    return Math.max(1, Math.round(n / 1024)) + " KB"
  }

  function addonById(addonId) {
    for (var i = 0; i < root.addonsInstalled.length; i++)
      if (root.addonsInstalled[i].id === addonId) return root.addonsInstalled[i]
    return null
  }

  function addonMatchesKind(slot, kind) {
    var kinds = (slot && slot.deviceKinds) || []
    return kinds.length === 0 || kinds.indexOf(kind) >= 0
  }

  function openAddonUrl(url) {
    if (/^https:\/\/[^\s]+$/.test(String(url || "")))
      Util.execArgv(["xdg-open", String(url)])
  }

  Process {
    id: addonProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var r = JSON.parse(text)
          if (r && r.ok === false) {
            root.errorText = String(r.error || "error").slice(0, 200)
          } else {
            if (r && r.addons) root.applyAddonsPayload(r.addons)
            root.errorText = ""
          }
        } catch (e) {
          root.errorText = strings.t("error.backend")
        }
      }
    }
    onExited: {
      if (root.addonQueue.length > 0) Qt.callLater(root.pumpAddon)
      else Qt.callLater(root.refresh)
    }
  }

  function pumpAddon() {
    if (addonProc.running || addonQueue.length === 0) return
    var nextArgs = addonQueue[0]
    addonQueue = addonQueue.slice(1)
    addonProc.command = [root.backend, "addons"].concat(nextArgs)
    addonProc.running = true
  }

  function runAddonCli(args) {
    addonQueue = addonQueue.concat([args])
    pumpAddon()
  }

  function runAddonAction(addonId, args) {
    runAddonCli(["run", addonId].concat(args))
  }

  function solaarAction(cmd) {
    if (cmd === "solaar-dismiss") solaarDismissed = true
    solaarQueue = solaarQueue.concat([[backend, cmd]])
    pumpSolaar()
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
    solaarQueue = solaarQueue.concat([[backend, "keyboard-pointers", show ? "show" : "hide"]])
    pumpSolaar()
  }

  function setSliderSnap(devId, key, on) {
    if (!devId || !key) return
    var k = devId + ":" + key
    var next = Object.assign({}, root.snapSliders)
    if (on) next[k] = true
    else delete next[k]
    root.snapSliders = next
    root.snapRevision++
    var q = root.snapQueue.filter(function(job) { return job.key !== k })
    q.push({ key: k, on: !!on })
    root.snapQueue = q
    pumpSnap()
  }

  function pumpSnap() {
    if (snapProc.running || root.snapQueue.length === 0) return
    var job = root.snapQueue[0]
    root.snapQueue = root.snapQueue.slice(1)
    snapProc.command = [root.backend, "snap-set", job.key, job.on ? "1" : "0"]
    snapProc.running = true
  }

  Process {
    id: snapProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.onBackendError(text) }
    onExited: {
      root.snapRevision++
      if (root.snapQueue.length > 0) Qt.callLater(root.pumpSnap)
      else Qt.callLater(root.refresh)
    }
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
    if (popupOpen) { dragging = false; editingCount = 0; skippedRefreshes = 0; actionErrorActive = false; errorText = ""; refresh() }
    else { root.finishEditing(false); addonsView = false; cancelResetConfirm() }
  }

  // omarchy-shell jmdco.indrop toggle | open | close (and shell summon/hide/toggle)
  IpcHandler {
    target: "jmdco.indrop"
    function open(): void { root.ipcOpen() }
    function close(): void { root.ipcClose() }
    function toggle(): void { root.ipcToggle() }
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
    property point hostPos: Qt.point(0, 0)

    function syncHostPos() {
      if (host) hostPos = host.mapToItem(column, 0, 0)
    }

    onHostHotChanged: if (hostHot) syncHostPos()
    onVisibleChanged: if (visible) syncHostPos()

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
    activeFocusOnTab: visible
    onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(sw)
    Keys.onReturnPressed: function(e) { e.accepted = true; sw.toggled() }
    Keys.onEnterPressed: function(e) { e.accepted = true; sw.toggled() }
    Keys.onSpacePressed: function(e) { e.accepted = true; sw.toggled() }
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
        visible: swMouse.containsMouse || sw.activeFocus
        color: "transparent"
        radius: Style.cornerRadius
        borderSpec: Border.controlSpec(sw.activeFocus ? "focus" : "hover-cursor", Commons.Color.foreground, Commons.Color.accent)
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

  // InDrop's slider: a copy of Omarchy's PanelSlider (Ui/PanelSlider.qml) with two changes.
  // 1. The MouseArea sets preventStealing, so the surrounding Flickable can never steal
  //    the mouse grab from a drag (a stolen grab fires canceled and drops the knob).
  // 2. canceled keeps the knob where the drag left it and reports it as released,
  //    instead of snapping liveValue back to the old value.
  component DragSlider: Item {
    id: root
  
    property QtObject bar: null
    property real value: 0
    property real minimum: 0
    property real maximum: 1
    property real step: 0.05
    property bool integer: false
    property color trackColor: bar ? Style.selectedFillFor(bar.foreground, Commons.Color.accent) : "#333"
    property color fillColor: bar ? bar.foreground : Commons.Color.foreground
    property color knobColor: bar ? bar.foreground : Commons.Color.foreground
    property bool dragging: false
    property real trackHeight: Math.max(4, Math.round(Style.spacing.controlHeight * 0.11))
    property real knobSize: Math.max(14, Math.round(Style.spacing.controlHeight * 0.38))
    property real liveValue: value
  
    // Notches cut into the track at the supplied fractions. The caller supplies
    // positions using the same value-to-position mapping as the knob.
    property var ticks: []
    property color tickColor: bar ? bar.background : Commons.Color.background
  
    onValueChanged: if (!dragging) liveValue = value
  
    signal moved(real value)
    signal released(real value)
  
    // Right-click is a secondary action on the whole track — audio uses it to
    // mute the channel the slider belongs to. Dragging stays left-button only.
    signal rightClicked()
  
    implicitWidth: Style.space(200)
    implicitHeight: Math.max(Style.space(22), knobSize + Style.spacing.md)
  
    readonly property real range: Math.max(0.0001, maximum - minimum)
    readonly property real progress: Math.max(0, Math.min(1, (liveValue - minimum) / range))
    readonly property bool _hot: mouseArea.containsMouse || root.dragging || root.activeFocus
    // In a mirrored (right-to-left) layout the anchored fill already starts at
    // the right; the knob, ticks, and pointer are placed by x, so they flip here.
    readonly property bool mirrored: LayoutMirroring.enabled
    function trackX(fraction) {
      return track.x + track.width * (root.mirrored ? 1 - fraction : fraction)
    }

    BorderSurface {
      anchors.fill: parent
      visible: root.activeFocus
      color: "transparent"
      radius: Style.cornerRadius
      borderSpec: Border.controlSpec("focus", Commons.Color.foreground, Commons.Color.accent)
    }
  
    Rectangle {
      id: track
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.leftMargin: root.knobSize / 2
      anchors.rightMargin: root.knobSize / 2
      height: root.trackHeight
      radius: height / 2
      color: root.trackColor
    }
  
    Rectangle {
      id: fill
      anchors.verticalCenter: track.verticalCenter
      anchors.left: track.left
      height: track.height
      radius: track.radius
      color: root.fillColor
      width: track.width * root.progress
  
      Behavior on width {
        enabled: !root.dragging
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }
    }
  
    Repeater {
      model: root.ticks
      Rectangle {
        required property var modelData
        objectName: "sliderTick"
        readonly property real tickValue: modelData.value
        width: modelData.major ? Math.max(2, Style.space(3)) : Math.max(1, Style.space(1.5))
        height: root.trackHeight + Style.space(4)
        radius: 1
        color: root.tickColor
        anchors.verticalCenter: track.verticalCenter
        x: root.trackX(modelData.fraction) - width / 2
      }
    }
  
    BorderSurface {
      id: knob
      width: root.knobSize
      height: root.knobSize
      radius: root.knobSize / 2
      color: root.knobColor
      borderSpec: Border.flat(root.bar ? root.bar.background : "#101315", Math.max(1, Style.space(2)))
      anchors.verticalCenter: track.verticalCenter
      x: root.trackX(root.progress) - width / 2
      scale: root._hot ? 1.15 : 1.0
  
      Behavior on x {
        enabled: !root.dragging
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }
  
      Behavior on scale {
        NumberAnimation { duration: Style.duration(110); easing.type: Easing.OutCubic }
      }
    }
  
    MouseArea {
      id: mouseArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton
  
      function valueFromX(x) {
        if (track.width <= 0) return root.minimum
        var fraction = Math.max(0, Math.min(1, (x - track.x) / track.width))
        if (root.mirrored) fraction = 1 - fraction
        var raw = root.minimum + fraction * root.range
        if (root.integer) raw = Math.round(raw)
        return Math.max(root.minimum, Math.min(root.maximum, raw))
      }
  
      onPressed: function(mouse) {
        if (mouse.button !== Qt.LeftButton) return
        root.dragging = true
        var next = valueFromX(mouse.x)
        root.liveValue = next
        root.moved(next)
      }
      onClicked: function(mouse) {
        if (mouse.button === Qt.RightButton) root.rightClicked()
      }
      onPositionChanged: function(mouse) {
        if (!root.dragging) return
        var next = valueFromX(mouse.x)
        root.liveValue = next
        root.moved(next)
      }
      onReleased: function(mouse) {
        if (mouse.button !== Qt.LeftButton) return
        root.dragging = false
        root.released(root.liveValue)
        root.liveValue = root.value
      }
    // Never let an ancestor (the panel Flickable) steal this drag.
    preventStealing: true
    onCanceled: {
      if (!root.dragging) return
      // Keep the value the drag reached instead of dropping back to root.value.
      var kept = root.liveValue
      root.dragging = false
      root.released(kept)
    }
      onWheel: function(wheel) {
        if (wheel.angleDelta.y === 0) return
        var delta = wheel.angleDelta.y > 0 ? root.step : -root.step
        var next = Math.max(root.minimum, Math.min(root.maximum, root.liveValue + delta))
        if (root.integer) next = Math.round(next)
        root.liveValue = next
        root.moved(next)
        root.released(next)
      }
    }
  }

  component SliderRow: Column {
    id: sr
    property string label: ""
    property string deviceKey: ""
    property string snapKey: ""
    readonly property bool snapEnabled: sr.snapKey !== "" && sr.deviceKey !== ""
      && root.snapSliders[sr.deviceKey + ":" + sr.snapKey] === true
    property real value: 0
    property real minimum: 0
    property real maximum: 1
    property real step: 0.05
    // Visual default on the scale. Both sliders use a multiplier with ×1.00 as the default.
    property real origin: 1
    property bool logarithmic: false
    property bool big: false
    readonly property var quarterTicks: {
      var out = []
      if (sr.maximum < sr.minimum) return out
      var first = Math.ceil(sr.minimum * 4 - 0.000001)
      var last = Math.floor(sr.maximum * 4 + 0.000001)
      for (var i = first; i <= last; i++) {
        var v = i / 4
        var frac = (sr.toSlider(v) - slider.minimum) / slider.range
        out.push({
          value: v,
          fraction: Math.max(0, Math.min(1, frac)),
          major: i % 4 === 0
        })
      }
      return out
    }
    property string minLabel: strings.t("scale.slower")
    property string maxLabel: strings.t("scale.faster")
    property string note: ""
    signal moved(real v)
    signal released(real v, string targetDevId)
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

    // Quarter steps always refer to the displayed multiplier, including on
    // the logarithmic scroll slider. Typed values never use these helpers.
    function quarterSnap(v) {
      var n = Math.round(Number(v) * 4) / 4
      return Math.max(sr.minimum, Math.min(sr.maximum, n))
    }

    function quarterWheel(v, steps) {
      var current = Number(v)
      var q = current * 4
      var nearest = Math.round(q)
      var aligned = Math.abs(q - nearest) < 0.000001
      var n = current
      if (steps > 0) {
        var up = aligned ? nearest + 1 : Math.floor(q) + 1
        n = (up + steps - 1) / 4
      } else if (steps < 0) {
        var down = aligned ? nearest - 1 : Math.ceil(q) - 1
        n = (down + steps + 1) / 4
      }
      return Math.max(sr.minimum, Math.min(sr.maximum, n))
    }

    function toggleSnap() {
      if (sr.editing) sr.commitTyped()
      sr.flushWheel()
      wheelLayer.accum = 0
      root.setSliderSnap(sr.deviceKey, sr.snapKey, !sr.snapEnabled)
    }

    // Snap a dragged slider position to the default when it is close in
    // track space. Typed values must not go through this.
    function snapDrag(sliderValue) {
      if (sr.snapEnabled) return sr.quarterSnap(sr.fromSlider(sliderValue))
      if (sr.originInRange && Math.abs(sr.sliderFrac(sliderValue) - sr.originFrac) <= sr.snapZone)
        return sr.snap(sr.origin)
      return sr.snap(sr.fromSlider(sliderValue))
    }

    function parseValue(s) {
      var t = String(s).trim()
      t = t.replace(/^[×xX+]/, "")
      t = t.replace(/[×xX]$/, "")
      // Normalize localized digits (e.g. Persian ۰-۹, Bengali ০-৯) and decimal separators back to ASCII.
      var zeroDigit = Commons.I18n.zeroDigit || "0"
      if (zeroDigit !== "0") {
        var z = zeroDigit.charCodeAt(0)
        var out = ""
        for (var i = 0; i < t.length; i++) {
          var code = t.charCodeAt(i)
          out += (code >= z && code <= z + 9) ? String(code - z) : t.charAt(i)
        }
        t = out
      }
      var dec = Commons.I18n.decimal || "."
      if (dec !== ".") t = t.split(dec).join(".")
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

    // Set when a pointer drag ends; consumed by onReleased so only pointer
    // releases snap to the default mark. Wheel steps never snap.
    property bool pointerRelease: false

    property string initialEditText: ""

    function endEdit() {
      if (!sr.editing) return
      sr.editing = false
      root.editingCount = Math.max(0, root.editingCount - 1)
      if (root.activeEditor === sr) root.activeEditor = null
      editField.selectOnRelease = false
      editField.deselect()
      var hadFocus = editField.activeFocus
      if (editField.focus || hadFocus) {
        editField.focus = false
        if (hadFocus && root.popupOpen && !root.activeEditor) panelFlick.forceActiveFocus()
      }
    }

    function containsEditorPoint(item, x, y) {
      var pos = item.mapToItem(editField, x, y)
      return editField.visible && pos.x >= 0 && pos.y >= 0
        && pos.x < editField.width && pos.y < editField.height
    }

    function containsSliderPoint(item, x, y) {
      var pos = item.mapToItem(slider, x, y)
      return sr.visible && slider.visible && pos.x >= 0 && pos.y >= 0
        && pos.x < slider.width && pos.y < slider.height
    }

    function finishEdit(allowCommit) {
      if (!sr.editing) return
      if (allowCommit && editField.text !== sr.initialEditText) sr.commitTyped()
      else sr.cancelTyped()
    }

    function commitTyped() {
      if (!sr.editing) return
      var n = parseValue(editField.text)
      endEdit()
      if (!isFinite(n)) return
      n = snap(n)
      sr.animateDisplay = true
      sr.displayNum = n
      sr.released(n, sr.deviceKey)
    }

    function cancelTyped() {
      if (!sr.editing) return
      endEdit()
      editField.text = formatValue(sr.displayNum)
    }

    property bool editHadFocus: false

    function focusEdit() {
      if (!sr.editing || !editField.visible) return
      editField.forceActiveFocus()
      editField.selectAll()
      if (editField.activeFocus) sr.editHadFocus = true
    }

    function syncFieldText() {
      if (!sr.editing) editField.text = formatValue(sr.displayNum)
    }
    onDisplayNumChanged: syncFieldText()
    onEditingChanged: syncFieldText()

    function beginEdit() {
      if (!sr.editing) {
        root.finishEditing(true)
        editField.text = formatValue(sr.displayNum)
        sr.initialEditText = editField.text
        sr.editing = true
        root.activeEditor = sr
        sr.editHadFocus = false
        root.editingCount = root.editingCount + 1
      }
      Qt.callLater(sr.focusEdit)
    }

    Component.onCompleted: {
      displayNum = value
      animateDisplay = true
      syncFieldText()
      root.sliderRows = root.sliderRows.concat([sr])
    }
    // Wheel / touchpad scroll updates the display immediately but applies once,
    // shortly after scrolling pauses. Remember which device was scrolled so
    // switching tabs during the debounce flushes to that device, not the new tab.
    property bool wheelPending: false
    property string wheelDeviceId: ""
    function flushWheel() {
      if (!sr.wheelPending) return
      wheelApply.stop()
      var targetId = sr.wheelDeviceId || sr.deviceKey
      sr.wheelPending = false
      sr.wheelDeviceId = ""
      sr.released(sr.displayNum, targetId)
    }
    Timer {
      id: wheelApply
      interval: 280
      onTriggered: sr.flushWheel()
    }

    Component.onDestruction: {
      if (slider.dragging) root.dragging = false
      sr.flushWheel()
      if (sr.editing) {
        sr.editing = false
        root.editingCount = Math.max(0, root.editingCount - 1)
      }
      if (root.activeEditor === sr) root.activeEditor = null
      root.sliderRows = root.sliderRows.filter(function(row) { return row !== sr })
    }
    onDeviceKeyChanged: {
      endEdit()
      sr.flushWheel()
      wheelLayer.accum = 0
      animateDisplay = false
      displayNum = value
      animateDisplay = true
    }
    onValueChanged: {
      if (!slider.dragging && !sr.editing && !sr.wheelPending) displayNum = value
    }

    function stepByKey(deltaSteps, fine) {
      var shown
      if (sr.snapEnabled && !fine) {
        shown = sr.quarterWheel(sr.displayNum, deltaSteps)
      } else if (fine) {
        shown = sr.snap(sr.displayNum + deltaSteps * 0.01)
      } else {
        var base = sr.toSlider(sr.displayNum)
        var next = Math.max(slider.minimum, Math.min(slider.maximum, base + deltaSteps * slider.step))
        shown = sr.snap(sr.fromSlider(next))
      }
      applyKeyValue(shown)
    }

    function applyKeyValue(shown) {
      shown = sr.snap(shown)
      sr.animateDisplay = false
      sr.displayNum = shown
      slider.liveValue = sr.toSlider(shown)
      if (!sr.wheelPending) sr.wheelDeviceId = sr.deviceKey
      sr.wheelPending = true
      wheelApply.restart()
    }

    Behavior on displayNum {
      enabled: sr.animateDisplay
      NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic }
    }

    Item {
      width: parent.width
      implicitHeight: Math.max(srLabel.implicitHeight, valueBox.implicitHeight, snapToggle.visible ? snapToggle.implicitHeight : 0)
      Label {
        id: srLabel
        text: sr.label
        font.bold: sr.big
        font.pixelSize: sr.big ? Style.font.subtitle : Style.font.body
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: snapToggle.visible ? snapToggle.left : valueBox.left
        anchors.rightMargin: Style.space(8)
      }
      Item {
        id: snapToggle
        visible: sr.snapKey !== "" && sr.deviceKey !== ""
        activeFocusOnTab: visible
        onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(snapToggle)
        Keys.onReturnPressed: function(e) { e.accepted = true; sr.toggleSnap() }
        Keys.onEnterPressed: function(e) { e.accepted = true; sr.toggleSnap() }
        Keys.onSpacePressed: function(e) { e.accepted = true; sr.toggleSnap() }
        anchors.right: valueBox.left
        anchors.rightMargin: Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        implicitWidth: snapBox.width + Style.space(4) + snapText.implicitWidth
        implicitHeight: Math.max(Style.space(20), snapText.implicitHeight)

        BorderSurface {
          id: snapBox
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(14)
          height: Style.space(14)
          radius: Math.min(Style.cornerRadius, 4)
          color: sr.snapEnabled ? Commons.Color.accent : Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent)
          borderSpec: snapToggle.activeFocus
            ? Border.controlSpec("focus", Commons.Color.foreground, Commons.Color.accent)
            : (sr.snapEnabled
              ? Border.flat(Commons.Color.accent, 1)
              : Border.flat(Util.alpha(Commons.Color.foreground, 0.4), 1))
          Text {
            anchors.centerIn: parent
            visible: sr.snapEnabled
            text: "󰄬"
            color: Commons.Color.background
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }
        }
        Label {
          id: snapText
          anchors.left: snapBox.right
          anchors.leftMargin: Style.space(4)
          anchors.verticalCenter: parent.verticalCenter
          text: strings.t("slider.snap")
          font.pixelSize: Style.font.caption
          color: sr.snapEnabled ? Commons.Color.accent : Commons.Color.popups.text
        }
        MouseArea {
          id: snapMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          acceptedButtons: Qt.LeftButton
          onClicked: sr.toggleSnap()
          ClampedToolTip {
            host: snapMouse
            tipText: strings.t("slider.snapTooltip")
          }
        }
      }
      Item {
        id: valueBox
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        implicitWidth: Math.max(sampleLabel.implicitWidth, editField.implicitWidth)
        implicitHeight: editField.implicitHeight

        Label {
          id: sampleLabel
          visible: false
          text: sr.sampleText
          font.pixelSize: sr.big ? Style.font.subtitle : Style.font.body
          font.bold: sr.big
        }

        // The value is always an Omarchy TextField, read-only until clicked, so the
        // click lands on the field itself and Qt gives it focus on press
        // (TextInput activeFocusOnPress). The old overlay MouseArea opened the
        // editor only on release and handed focus over with Qt.callLater, which
        // left the field selected but not focused, so typing went nowhere.
        // Same idea as Omarchy's inline editors: the TextField owns the click.
        TextField {
          id: editField
          activeFocusOnTab: false
          readonly property bool showDefault: sr.atDefault && !sr.editing
          readOnly: !sr.editing
          selectByMouse: sr.editing
          color: showDefault ? Commons.Color.accent : Commons.Color.popups.text
          font.bold: sr.big || showDefault
          background: BorderSurface {
            visible: sr.editing
            color: Style.controlFill(editField.activeFocus, editField.hovered, Commons.Color.foreground, Commons.Color.accent)
            borderSpec: Border.controlSpec(editField.activeFocus ? "focus" : "normal", Commons.Color.foreground, Commons.Color.accent)
            radius: Style.cornerRadius
          }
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
          onVisibleChanged: if (visible) Qt.callLater(sr.focusEdit)
          onActiveFocusChanged: {
            if (activeFocus) { if (sr.editing) sr.editHadFocus = true; return }
            // Only commit on focus loss if the field really had focus during
            // this edit; a focus change while it is still being shown must not
            // close the editor before the user can type.
            if (sr.editing && sr.editHadFocus) sr.commitTyped()
          }
          // Clicking the value starts editing and selects it on release, so typing
          // immediately replaces the number (selecting on press gets cleared by TextInput on release).
          property bool selectOnRelease: false
          onPressed: function(event) {
            if (!sr.editing) {
              selectOnRelease = true
              sr.beginEdit()
            }
          }
          onReleased: function(event) {
            if (selectOnRelease) {
              selectOnRelease = false
              Qt.callLater(function() {
                if (sr.editing && editField.activeFocus) editField.selectAll()
              })
            }
          }
          ClampedToolTip { host: editField; tipText: editField.hovered && !sr.editing ? strings.t("value.editHint") : "" }
        }
      }
    }

    Item {
      id: sliderBox
      width: parent.width
      implicitHeight: slider.implicitHeight + endLabels.implicitHeight + Style.space(2)

      DragSlider {
        id: slider
        width: parent.width
        bar: root.bar
        activeFocusOnTab: sr.visible
        onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(sr)
        Keys.onPressed: function(event) {
          var fine = !!(event.modifiers & Qt.ShiftModifier)
          if (event.key === Qt.Key_Left || event.key === Qt.Key_H) {
            event.accepted = true
            sr.stepByKey(-1, fine)
          } else if (event.key === Qt.Key_Right || event.key === Qt.Key_L) {
            event.accepted = true
            sr.stepByKey(1, fine)
          } else if (event.key === Qt.Key_Home) {
            event.accepted = true
            sr.applyKeyValue(sr.minimum)
          } else if (event.key === Qt.Key_End) {
            event.accepted = true
            sr.applyKeyValue(sr.maximum)
          } else if ((event.key === Qt.Key_0 || event.key === Qt.Key_Backspace) && sr.originInRange) {
            event.accepted = true
            sr.applyKeyValue(sr.origin)
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            event.accepted = true
            sr.beginEdit()
          }
        }
        value: sr.toSlider(sr.value)
        minimum: sr.toSlider(sr.minimum)
        maximum: sr.toSlider(sr.maximum)
        step: sr.logarithmic ? (sr.toSlider(sr.maximum) - sr.toSlider(sr.minimum)) / 100 : sr.step
        ticks: sr.quarterTicks
        onDraggingChanged: {
          if (dragging) root.finishEditing(false)
          root.dragging = dragging
          if (!dragging) {
            // PanelSlider clears dragging before it emits released.
            sr.pointerRelease = true
            Qt.callLater(function() { sr.pointerRelease = false })
          }
        }
        onMoved: function(v) {
          // Snap to the default mark during pointer drag so the snap is felt;
          // wheel / two-finger scroll uses wheelLayer and never hits this handler.
          var shown = sr.snapDrag(v)
          slider.liveValue = sr.toSlider(shown)
          sr.displayNum = shown
          // Display only while the pointer is down. Applying here ran
          // bin/indrop -> hyprctl eval hl.device on every move, which changes
          // the pointer speed live and re-applies every input device config
          // mid-drag. The value is applied once, on release.
        }
        onReleased: function(v) {
          var shown = sr.snapDrag(v)
          sr.pointerRelease = false
          sr.displayNum = shown
          slider.liveValue = sr.toSlider(shown)
          sr.released(shown, sr.deviceKey)
        }
      }

      // Wheel / two-finger scroll over the slider. Handles both mouse notches
      // (angleDelta) and touchpad pixel scrolling (pixelDelta), and never snaps
      // to the default mark, so the value cannot get stuck at x1.00.
      Item {
        id: wheelLayer
        anchors.fill: slider
        property real accum: 0
        WheelHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          onWheel: function(event) {
            event.accepted = true
            if (slider.dragging) return
            root.finishEditing(false)
            var px = event.pixelDelta.y
            var ang = event.angleDelta.y
            var steps = 0
            if (px !== 0) {
              wheelLayer.accum += px
              var pxPerStep = 24
              steps = wheelLayer.accum > 0 ? Math.floor(wheelLayer.accum / pxPerStep) : Math.ceil(wheelLayer.accum / pxPerStep)
              wheelLayer.accum -= steps * pxPerStep
            } else if (ang !== 0) {
              wheelLayer.accum += ang
              steps = wheelLayer.accum > 0 ? Math.floor(wheelLayer.accum / 120) : Math.ceil(wheelLayer.accum / 120)
              wheelLayer.accum -= steps * 120
            }
            if (event.phase === Qt.ScrollEnd) {
              wheelLayer.accum = 0
              if (steps === 0) { sr.flushWheel(); return }
            }
            if (steps === 0) return
            var shown
            if (sr.snapEnabled) {
              shown = sr.quarterWheel(sr.displayNum, steps)
            } else {
              var base = sr.toSlider(sr.displayNum)
              var next = Math.max(slider.minimum, Math.min(slider.maximum, base + steps * slider.step))
              shown = sr.snap(sr.fromSlider(next))
            }
            sr.animateDisplay = false
            sr.displayNum = shown
            slider.liveValue = sr.toSlider(shown)
            if (!sr.wheelPending) sr.wheelDeviceId = sr.deviceKey
            sr.wheelPending = true
            if (event.phase === Qt.ScrollEnd) sr.flushWheel()
            else wheelApply.restart()
          }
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
      focusable: true
      onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(cr)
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

  component AddonGroups: Column {
    id: groups
    property var items: []
    property Component itemDelegate
    readonly property var nativeItems: (groups.items || []).filter(function(a) { return !(a && a.type === "companion") })
    readonly property var companionItems: (groups.items || []).filter(function(a) { return !!(a && a.type === "companion") })
    width: parent ? parent.width : 0
    spacing: Style.space(8)
    visible: groups.nativeItems.length > 0 || groups.companionItems.length > 0

    Column {
      width: parent.width
      spacing: Style.space(8)
      visible: groups.nativeItems.length > 0
      Dim {
        width: parent.width
        text: strings.t("addons.nativeGroup")
        opacity: 0.8
      }
      Repeater {
        model: groups.nativeItems
        delegate: groups.itemDelegate
      }
    }

    PanelSeparator {
      width: parent.width
      visible: groups.nativeItems.length > 0 && groups.companionItems.length > 0
    }

    Column {
      width: parent.width
      spacing: Style.space(8)
      visible: groups.companionItems.length > 0
      Dim {
        width: parent.width
        text: strings.t("addons.companionGroup")
        opacity: 0.8
      }
      Repeater {
        model: groups.companionItems
        delegate: groups.itemDelegate
      }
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
          Label { text: card.dev.name || ""; font.bold: true; font.pixelSize: Style.font.subtitle; width: parent.width }
          Item { width: 1; height: Style.space(7) }  // gap between the name line and the description
          Dim { text: card.dev.kind ? (root.kindLabel(card.dev) + "  ·  " + root.capsLabel(card.dev)) : ""; width: parent.width }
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
        visible: !!card.dev.role && card.dev.role !== "pointer"
        text: strings.t("keyboardPointer.note")
      }
    }

    // Pointer speed and acceleration.
    SectionBox {
      SliderRow {
        big: true
        deviceKey: card.dev.id || ""
        snapKey: "sensitivity"
        origin: 1
        label: strings.t("setting.sensitivity")
        value: root.sensitivityShown(card.v.sensitivity)
        minimum: 0
        maximum: 2
        step: 0.05
        onReleased: function(x, devId) {
          var id = devId || card.dev.id
          if (id) root.setValue(id, "sensitivity", root.shownToSensitivity(x))
        }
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
        deviceKey: card.dev.id || ""
        snapKey: "scroll_factor"
        logarithmic: true
        origin: 1
        minimum: root.scrollMin(card.dev)
        maximum: root.scrollMax(card.dev)
        step: 0.05
        note: card.dev.kind === "touchpad" ? strings.t("setting.scroll_factor.hint") : ""
        label: strings.t("setting.scroll_factor")
        value: root.scrollShown(card.dev)
        onReleased: function(x, devId) {
          var id = devId || card.dev.id
          var dev = (devId && root.deviceById(devId)) || card.dev
          if (id) root.setValue(id, "scroll_factor", root.shownToScroll(x, dev))
        }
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
        value: {
          if (card.v.scroll_method === "on_button_down") {
            if (card.v.scroll_button) return String(card.v.scroll_button)
            var hasMiddle = (card.dev.scrollButtons || []).some(function(b) { return b.code === 274 })
            if (hasMiddle) return "274"
          }
          return "off"
        }
        options: [{ value: "off", label: strings.t("scrollButton.off") }].concat((card.dev.scrollButtons || []).map(function(b) {
          return { value: String(b.code), label: strings.t("button." + b.label.toLowerCase().replace(/ /g, "")) }
        }))
        onPicked: function(x) {
          var devId = card.dev.id
          if (x === "off") {
            if (card.dev.kind === "trackpoint" || (card.dev.defaults && card.dev.defaults.scroll_method === "on_button_down")) {
              root.setValue(devId, "scroll_method", "no_scroll")
              if (card.v.scroll_button_lock) root.setValue(devId, "scroll_button_lock", false)
            } else {
              root.resetKeys(devId, "scroll_method,scroll_button,scroll_button_lock")
            }
          } else {
            root.setValue(devId, "scroll_method", "on_button_down")
            root.setValue(devId, "scroll_button", Number(x))
          }
        }
      }

      SwitchRow {
        visible: card.has("scroll_button_lock") && !(card.dev.caps && card.dev.caps.verticalWheel) && card.v.scroll_method === "on_button_down"
        label: strings.t("setting.scroll_button_lock")
        checked: !!card.v.scroll_button_lock
        onToggled: root.setValue(card.dev.id, "scroll_button_lock", !card.v.scroll_button_lock)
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

    // Optional enabled add-ons matching this device's kind (dynamically loaded).
    Repeater {
      model: root.addonSlots
      delegate: Loader {
        id: addonLoader
        required property var modelData
        readonly property string addonId: modelData ? modelData.id : ""
        readonly property bool applies: card.open && !!modelData && root.addonMatchesKind(modelData, card.dev.kind)
        width: parent ? parent.width : 0
        visible: applies && status === Loader.Ready
        active: applies && !!modelData.cardQmlPath
        source: active ? ("file://" + modelData.cardQmlPath) : ""
        onLoaded: {
          if (!item) return
          item.dev = Qt.binding(function() { return card.dev })
          item.addon = Qt.binding(function() { return root.addonById(addonLoader.addonId) || ({}) })
          item.addonStatus = Qt.binding(function() {
            var a = root.addonById(addonLoader.addonId)
            return (a && a.status) || ({})
          })
          item.runAction = function(args) { root.runAddonAction(addonLoader.addonId, args) }
        }
      }
    }

    Dim {
      width: parent.width
      visible: card.open && card.dev.kind !== "touchpad" && !!card.dev.caps && (card.dev.caps.buttonCount > 3 || card.dev.caps.keyboardInterface)
      text: strings.t("note.remap")
    }

    Dim {
      width: parent.width
      visible: card.open && card.dev.kind === "mouse" && card.dev.role === "pointer"
      text: strings.t("note.dpi")
    }

    Button {
      id: resetArmButton
      visible: card.open && (card.dev.overridden || []).length > 0 && root.resetConfirmId !== card.dev.id
      focusable: true
      onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(resetArmButton)
      text: strings.t("action.reset")
      fontSize: Style.font.caption
      onClicked: {
        root.armResetConfirm(card.dev.id)
        Qt.callLater(function() { if (resetCancelButton.visible) resetCancelButton.forceActiveFocus() })
      }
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
        focusable: true
        onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(resetYesButton)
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
        id: resetCancelButton
        focusable: true
        onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(resetCancelButton)
        text: strings.t("reset.cancel")
        fontSize: Style.font.caption
        onClicked: root.cancelResetConfirm()
      }
    }
  }

  // KeyboardPanel is Omarchy's layer-shell popup for panels with text input.
  // PopupCard is an xdg-popup, which "only receive[s] keys after a click/hover
  // routes focus through their parent surface" (KeyboardPanel.qml), so typing
  // into the value field after tapping the number was unreliable.
  KeyboardPanel {
    id: popup
    focusTarget: panelFlick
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
      function ensureVisible(item) {
        if (!item || contentHeight <= height) return
        var pos = item.mapToItem(column, 0, 0)
        var pad = Style.space(12)
        if (pos.y - pad < contentY) contentY = Math.max(0, pos.y - pad)
        else if (pos.y + item.height + pad > contentY + height)
          contentY = Math.min(contentHeight - height, pos.y + item.height + pad - height)
      }
      Keys.onEscapePressed: function(event) {
        event.accepted = true
        if (root.resetConfirmId !== "") root.cancelResetConfirm()
        else if (root.addonsView) root.addonsView = false
        else root.close()
      }

      // Passive observer: finish text editing on an outside press without
      // taking the click away from buttons, checkboxes, tabs, or sliders.
      Item {
        id: editDismissOverlay
        y: panelFlick.contentY
        width: panelFlick.width
        height: panelFlick.height
        z: 1000
        PointHandler {
          id: editDismissHandler
          acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
          onActiveChanged: {
            if (!active || !root.activeEditor) return
            var editor = root.activeEditor
            var pos = point.position
            if (editor.containsEditorPoint(editDismissOverlay, pos.x, pos.y)) return
            var onSlider = root.sliderRows.some(function(row) {
              return row.containsSliderPoint(editDismissOverlay, pos.x, pos.y)
            })
            editor.finishEdit(!onSlider)
          }
        }
      }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(10)

        Item {
          width: parent.width
          implicitHeight: Math.max(titleText.implicitHeight, headerRight.implicitHeight)
          Label {
            id: titleText
            text: strings.t("title")
            font.bold: true
            font.pixelSize: Style.font.subtitle
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
          }
          Row {
            id: headerRight
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)
            Button {
              id: addonsButton
              focusable: true
              iconText: "\u{F0431}"
              iconSize: Style.font.caption
              selected: root.addonsView
              bordered: true
              foreground: Commons.Color.foreground
              background: Commons.Color.background
              accent: Commons.Color.accent
              fontSize: Style.font.caption
              ClampedToolTip { host: addonsButton; tipText: strings.t(root.addonsView ? "addons.backTooltip" : "addons.tooltip") }
              onClicked: root.addonsView = !root.addonsView
            }
          }
        }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: !root.addonsView && root.loaded && !root.persisting
          Dim { width: parent.width; text: strings.t("persist.missing") }
          Button {
            id: persistEnableBtn
            focusable: true
            onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(persistEnableBtn)
            text: strings.t("persist.enable")
            bordered: true
            fontSize: Style.font.caption
            onClicked: root.installLoader()
          }
        }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: !root.addonsView && root.loaded && root.persisting && root.loaderOutdated
          Dim { width: parent.width; text: strings.t("persist.outdated") }
          Button {
            id: persistUpdateBtn
            focusable: true
            onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(persistUpdateBtn)
            text: strings.t("persist.update")
            bordered: true
            fontSize: Style.font.caption
            onClicked: root.installLoader()
          }
        }

        Dim {
          width: parent.width
          visible: root.errorText !== ""
          text: strings.t("error.prefix").arg(root.errorText)
          color: Commons.Color.urgent !== undefined ? Commons.Color.urgent : Commons.Color.popups.text
        }

        // Split Add-ons management panel: Installed (top) + Available (bottom).
        Column {
          width: parent.width
          spacing: Style.space(10)
          visible: root.addonsView

          SectionBox {
            Label {
              width: parent.width
              text: strings.t("addons.installed")
              font.bold: true
            }
            Dim {
              width: parent.width
              visible: root.addonsInstalled.length === 0
              text: strings.t("addons.installedEmpty")
            }
            AddonGroups {
              items: root.addonsInstalled
              itemDelegate: Component {
                Column {
                  required property var modelData
                  readonly property bool isCompanion: modelData && modelData.type === "companion"
                  width: parent ? parent.width : 0
                  spacing: Style.space(4)

                  Item {
                    width: parent.width
                    implicitHeight: Math.max(isCompanion ? 0 : checkBox.implicitHeight, instMeta.implicitHeight, instActions.implicitHeight)

                    Item {
                      id: checkBox
                      visible: !isCompanion
                      activeFocusOnTab: visible
                      onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(checkBox)
                      Keys.onReturnPressed: function(e) { e.accepted = true; root.runAddonCli([modelData.enabled ? "disable" : "enable", modelData.id]) }
                      Keys.onEnterPressed: function(e) { e.accepted = true; root.runAddonCli([modelData.enabled ? "disable" : "enable", modelData.id]) }
                      Keys.onSpacePressed: function(e) { e.accepted = true; root.runAddonCli([modelData.enabled ? "disable" : "enable", modelData.id]) }
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      implicitWidth: Style.space(22)
                      implicitHeight: Style.space(22)
                      BorderSurface {
                        anchors.centerIn: parent
                        width: Style.space(18)
                        height: Style.space(18)
                        radius: Math.min(Style.cornerRadius, 4)
                        color: modelData.enabled ? Commons.Color.accent : Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent)
                        borderSpec: checkBox.activeFocus
                          ? Border.controlSpec("focus", Commons.Color.foreground, Commons.Color.accent)
                          : (modelData.enabled
                            ? Border.flat(Commons.Color.accent, 1)
                            : Border.flat(Util.alpha(Commons.Color.foreground, 0.4), 1))
                        Text {
                          anchors.centerIn: parent
                          visible: !!modelData.enabled
                          text: "󰄬"
                          color: Commons.Color.background
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }
                      }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.runAddonCli([modelData.enabled ? "disable" : "enable", modelData.id])
                      }
                    }

                    Column {
                      id: instMeta
                      anchors.left: isCompanion ? parent.left : checkBox.right
                      anchors.leftMargin: isCompanion ? 0 : Style.space(8)
                      anchors.right: instActions.left
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(1)
                      Label {
                        width: parent.width
                        text: modelData.name || modelData.id
                        font.bold: true
                        elide: Text.ElideRight
                      }
                      Dim {
                        width: parent.width
                        visible: !!(modelData.version || modelData.author)
                        text: modelData.version
                          ? strings.t("addons.byAuthor").arg(modelData.version).arg(modelData.author || "unknown")
                          : strings.t("addons.byAuthorOnly").arg(modelData.author || "unknown")
                      }
                    }

                    Row {
                      id: instActions
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(6)
                      Button {
                        id: companionOpenBtn
                        visible: isCompanion
                        focusable: true
                        onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(companionOpenBtn)
                        text: strings.t("addons.open")
                        bordered: true
                        fontSize: Style.font.caption
                        onClicked: root.runAddonCli(["open", modelData.id])
                      }
                      Button {
                        id: addonUninstallBtn
                        focusable: true
                        onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(addonUninstallBtn)
                        text: strings.t("addons.uninstall")
                        foreground: Commons.Color.urgent
                        bordered: true
                        fontSize: Style.font.caption
                        onClicked: root.runAddonCli(["uninstall", modelData.id])
                      }
                    }
                }

                Dim {
                  width: parent.width
                  visible: !!modelData.description
                  text: modelData.description || ""
                }
                }
              }
            }
          }

          SectionBox {
            Label {
              width: parent.width
              text: strings.t("addons.available")
              font.bold: true
            }
            Dim {
              width: parent.width
              visible: root.addonsAvailable.length === 0
              text: strings.t("addons.availableEmpty")
            }
            AddonGroups {
              items: root.addonsAvailable
              itemDelegate: Component {
                Column {
                  required property var modelData
                  width: parent ? parent.width : 0
                  spacing: Style.space(6)

                  Column {
                    width: parent.width
                    spacing: Style.space(1)
                    Label {
                      width: parent.width
                      text: modelData.name || modelData.id
                      font.bold: true
                    }
                    Dim {
                      width: parent.width
                      visible: !!(modelData.version || modelData.author)
                      text: modelData.version
                        ? strings.t("addons.byAuthor").arg(modelData.version).arg(modelData.author || "unknown")
                        : strings.t("addons.byAuthorOnly").arg(modelData.author || "unknown")
                    }
                    Dim {
                      width: parent.width
                      visible: !!modelData.recommended
                      color: Commons.Color.accent
                      font.bold: true
                      text: strings.t("addons.recommended")
                    }
                }

                Dim {
                  width: parent.width
                  visible: !!modelData.description
                  text: modelData.description || ""
                }

                Row {
                  spacing: Style.space(6)
                  Button {
                    id: addonLearnMoreBtn
                    visible: !!modelData.url
                    focusable: true
                    onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(addonLearnMoreBtn)
                    text: strings.t("addons.learnMore")
                    fontSize: Style.font.caption
                    onClicked: root.openAddonUrl(modelData.url)
                  }
                  Button {
                    id: addonInstallBtn
                    focusable: true
                    onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(addonInstallBtn)
                    text: strings.t("addons.install")
                    bordered: true
                    fontSize: Style.font.caption
                    onClicked: root.runAddonCli(["install", modelData.id])
                  }
                }
                }
              }
            }
          }

          Item {
            width: parent.width
            implicitHeight: Math.max(backAddonsBtn.implicitHeight, clearCacheBtn.visible ? clearCacheBtn.implicitHeight : 0)
            Button {
              id: backAddonsBtn
              focusable: true
              onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(backAddonsBtn)
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("addons.back")
              fontSize: Style.font.caption
              onClicked: root.addonsView = false
            }
            Button {
              id: clearCacheBtn
              focusable: true
              onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(clearCacheBtn)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              visible: !!(root.addonsCache && root.addonsCache.count > 0)
              text: strings.t("addons.clearCache").arg(root.formatCacheBytes(root.addonsCache ? root.addonsCache.bytes : 0))
              fontSize: Style.font.caption
              onClicked: root.runAddonCli(["clear-cache"])
              ClampedToolTip { host: clearCacheBtn; tipText: strings.t("addons.clearCacheTooltip") }
            }
          }
        }

        Column {
          width: parent.width
          spacing: Style.space(10)
          visible: !root.addonsView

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
              focusable: true
              onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(tabButton)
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

        DeviceCard {
          visible: root.currentDevice !== null
          modelData: root.currentDevice || ({})
          index: 0
        }

        Button {
          id: kbToggleButton
          visible: root.loaded && root.keyboardPointers.length > 0
          focusable: true
          onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(kbToggleButton)
          text: strings.t(root.showKeyboardPointers ? "kbToggle.hide" : "kbToggle.show")
          ClampedToolTip { host: kbToggleButton; tipText: strings.t("kbToggle.tooltip") }
          fontSize: Style.font.caption
          onClicked: root.setKeyboardPointers(!root.showKeyboardPointers)
        }

          Button {
            id: reportButton
            visible: root.loaded
            focusable: true
            onActiveFocusChanged: if (activeFocus) panelFlick.ensureVisible(reportButton)
            text: strings.t("report.link")
            fontSize: Style.font.caption
            onClicked: root.reportIssue()
            ClampedToolTip { host: reportButton; tipText: strings.t("report.tooltip") }
          }
        }
      }
    }
  }
}
