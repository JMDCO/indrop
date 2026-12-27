import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Adaptive Trackpad Tuning add-on card section (loaded dynamically by BarWidget.qml).
// Uses only global Omarchy QML modules (QtQuick, qs.Commons, qs.Ui) so it works
// from ~/.local/share/indrop/addons/trackpad-autotune/.
BorderSurface {
  id: cardRoot

  property var dev: ({})
  property var addon: ({})
  property var addonStatus: ({})
  property var runAction: null

  readonly property bool tuneEnabled: !!(addonStatus && addonStatus.enabled)
  readonly property bool autoOn: !!(addonStatus && addonStatus.autoApply)
  readonly property string accessState: String((addonStatus && addonStatus.access) || "unknown")
  readonly property string serviceState: String((addonStatus && addonStatus.service) || "inactive")
  readonly property var devTune: (addonStatus && addonStatus.devices && dev && dev.id && addonStatus.devices[dev.id]) || null
  readonly property var tuneChanges: (devTune && devTune.changes) || []
  readonly property var tuneEvidence: (devTune && devTune.evidence) || ({})
  readonly property var autoNote: (devTune && devTune.autoNote) || null

  function trigger(args) {
    if (typeof runAction === "function") runAction(args)
  }

  width: parent ? parent.width : 0
  implicitHeight: inner.implicitHeight + pad * 2
  readonly property real pad: Style.space(10)
  radius: Style.cornerRadius
  color: Util.alpha(Commons.Color.foreground, 0.04)
  borderSpec: Border.flat(Util.alpha(Commons.Color.foreground, 0.14), 1)

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component HintText: Text {
    textFormat: Text.PlainText
    color: Qt.darker(Commons.Color.popups.text, 1.5)
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
    wrapMode: Text.WordWrap
  }

  component ToggleRow: Item {
    id: tr
    property string label: ""
    property bool checked: false
    signal toggled()
    width: parent ? parent.width : 0
    implicitHeight: Math.max(trLabel.implicitHeight, trTrack.implicitHeight)

    Label {
      id: trLabel
      text: tr.label
      anchors.left: parent.left
      anchors.right: trTrack.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
    }

    Item {
      id: trTrack
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      readonly property color onColor: Commons.Color.accent
      readonly property int cursorPad: Style.space(3)
      readonly property bool rounded: Style.cornerRadius > 0
      readonly property int trackHeight: Math.max(22, Math.round(Style.spacing.controlHeight * 0.55))
      readonly property int trackWidth: Math.round(trackHeight * 1.9)
      readonly property int knobInset: Math.max(
        Math.ceil(Math.max(trackSurf.borderTop, 1)) + 1,
        Math.round((trackHeight - Math.round(trackHeight * 0.72)) / 2)
      )
      readonly property int knobSize: Math.max(4, trackHeight - knobInset * 2)
      implicitWidth: trackWidth + cursorPad * 2
      implicitHeight: trackHeight + cursorPad * 2

      BorderSurface {
        anchors.fill: parent
        visible: trMouse.containsMouse
        color: "transparent"
        radius: Style.cornerRadius
        borderSpec: Border.controlSpec("hover-cursor", Commons.Color.foreground, Commons.Color.accent)
      }

      BorderSurface {
        id: trackSurf
        width: trTrack.trackWidth
        height: trTrack.trackHeight
        anchors.centerIn: parent
        radius: trTrack.rounded ? height / 2 : 0
        color: tr.checked
          ? trTrack.onColor
          : Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent)
        borderSpec: tr.checked
          ? Border.flat(trTrack.onColor, Math.max(1, Border.top(Border.controlSpec("selected", Commons.Color.foreground, Commons.Color.accent))))
          : Border.flat(Util.alpha(Commons.Color.foreground, 0.35), Math.max(1, Border.top(Border.controlSpec("normal", Commons.Color.foreground, Commons.Color.accent))))

        Behavior on color { ColorAnimation { duration: Style.duration(120) } }

        Rectangle {
          width: trTrack.knobSize
          height: trTrack.knobSize
          radius: trTrack.rounded ? width / 2 : 0
          y: trTrack.knobInset
          x: tr.checked ? (parent.width - width - trTrack.knobInset) : trTrack.knobInset
          color: tr.checked ? Commons.Color.background : Commons.Color.foreground
          Behavior on x { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
        }
      }

      MouseArea {
        id: trMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: tr.toggled()
      }
    }
  }

  Column {
    id: inner
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: cardRoot.pad
    spacing: Style.space(8)

    Item {
      width: parent.width
      implicitHeight: Math.max(sectionTitle.implicitHeight, serviceBadge.implicitHeight)
      Label {
        id: sectionTitle
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        text: "Adaptive trackpad tuning"
        font.bold: true
      }
      HintText {
        id: serviceBadge
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: cardRoot.serviceState === "active" ? "Active" : cardRoot.serviceState
      }
    }

    // Touchpad read access prompt
    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: cardRoot.accessState === "denied"
      HintText {
        width: parent.width
        text: "Touchpad read access is required to observe finger gestures. Grants read access to touchpad nodes only; keyboards stay locked."
      }
      Button {
        text: "Grant touchpad access"
        bordered: true
        fontSize: Style.font.caption
        onClicked: cardRoot.trigger(["grant-access"])
      }
    }

    // Auto-update toggle
    ToggleRow {
      visible: cardRoot.accessState !== "denied"
      label: "Auto-update settings"
      checked: cardRoot.autoOn
      onToggled: cardRoot.trigger([cardRoot.autoOn ? "auto-off" : "auto-on"])
    }

    // Live learning / watching / healthy status
    HintText {
      width: parent.width
      visible: cardRoot.accessState !== "denied" && !cardRoot.autoNote && cardRoot.tuneChanges.length === 0
      text: {
        if (!cardRoot.devTune || cardRoot.devTune.verdict === "collecting") {
          return "Learning your trackpad habits (" + (cardRoot.tuneEvidence.moves || 0) + "/200 moves, "
            + (cardRoot.tuneEvidence.scrolls || 0) + "/40 scrolls)…"
        }
        if (cardRoot.devTune.verdict === "watching" && cardRoot.devTune.previous)
          return "Watching last change: " + (cardRoot.devTune.previous.reason || "")
        return "Settings match your gestures (" + (cardRoot.tuneEvidence.moves || 0) + " moves, "
          + (cardRoot.tuneEvidence.scrolls || 0) + " scrolls observed)."
      }
    }

    // Auto-applied banner
    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: !!cardRoot.autoNote
      Label {
        width: parent.width
        font.bold: true
        color: Commons.Color.accent
        text: cardRoot.autoNote ? ("Auto-tuned: " + (cardRoot.autoNote.summary || "")) : ""
      }
      HintText {
        width: parent.width
        visible: !!(cardRoot.autoNote && cardRoot.autoNote.reason)
        text: cardRoot.autoNote ? String(cardRoot.autoNote.reason || "") : ""
      }
      Row {
        spacing: Style.space(6)
        Button {
          text: "Undo"
          bordered: true
          fontSize: Style.font.caption
          onClicked: cardRoot.trigger(["undo", cardRoot.dev.id])
        }
        Button {
          text: "OK"
          fontSize: Style.font.caption
          onClicked: cardRoot.trigger(["dismiss", cardRoot.dev.id])
        }
      }
    }

    // Suggested change / undo proposal
    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: cardRoot.tuneChanges.length > 0
      Label {
        width: parent.width
        font.bold: true
        text: cardRoot.devTune
          ? ((cardRoot.devTune.verdict === "undo" ? "Undo recommended: " : "Suggested change: ") + (cardRoot.devTune.summary || ""))
          : ""
      }
      HintText {
        width: parent.width
        text: cardRoot.tuneChanges.length > 0 ? String(cardRoot.tuneChanges[0].reason || "") : ""
      }
      Row {
        spacing: Style.space(6)
        Button {
          text: (cardRoot.devTune && cardRoot.devTune.verdict === "undo") ? "Undo" : "Apply"
          bordered: true
          fontSize: Style.font.caption
          onClicked: cardRoot.trigger(["apply", cardRoot.dev.id])
        }
        Button {
          visible: !!(cardRoot.devTune && cardRoot.devTune.verdict === "undo")
          text: "Keep anyway"
          fontSize: Style.font.caption
          onClicked: cardRoot.trigger(["keep", cardRoot.dev.id])
        }
      }
    }

    // Cleanup control: revoke touchpad udev rule directly from the UI
    Row {
      spacing: Style.space(6)
      visible: cardRoot.accessState === "ok"
      Button {
        text: "Revoke access"
        fontSize: Style.font.caption
        onClicked: cardRoot.trigger(["revoke-access"])
      }
    }
  }
}
