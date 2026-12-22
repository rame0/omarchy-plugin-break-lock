import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Quiet hours in the popup: the saved windows, each with a remove button, and
// a form to add one (days, from, to). The popup takes no keyboard, so times
// are set with ‹ › (15 minutes) and the mouse wheel (5 minutes).
Column {
  id: root

  property var strings: null
  property var rules: []
  property string mode: "postpone"
  property double activeUntil: 0

  signal rulesEdited(var list)
  signal modeEdited(string value)

  property var draftDays: []
  property int draftFrom: 15 * 60
  property int draftTo: 15 * 60 + 30
  property bool adding: false

  readonly property var formatLocale: Qt.locale(Commons.I18n.formatLocale)
  readonly property bool draftValid: draftDays.length > 0 && draftFrom !== draftTo

  spacing: Style.space(6)

  function t(key) { return strings ? strings.t(key) : key }

  // ISO day (1 = Monday) to the locale's short name.
  function dayName(iso) { return formatLocale.dayName(iso % 7, Locale.ShortFormat) }

  function daysLabel(days) {
    var names = []
    for (var i = 0; i < days.length; i++) names.push(dayName(days[i]))
    return days.length === 7 ? t("quiet.everyDay")
      : JSON.stringify(days) === "[1,2,3,4,5]" ? t("quiet.weekdays")
      : names.join(" ")
  }

  function plainRules() {
    var out = []
    for (var i = 0; i < rules.length; i++)
      out.push({ days: rules[i].days.slice(), from: rules[i].from, to: rules[i].to })
    return out
  }

  function toggleDay(iso) {
    var next = draftDays.slice()
    var at = next.indexOf(iso)
    if (at === -1) next.push(iso)
    else next.splice(at, 1)
    next.sort(function(a, b) { return a - b })
    draftDays = next
  }

  function step(minutes, delta) { return ((minutes + delta) % 1440 + 1440) % 1440 }

  function add() {
    if (!draftValid) return
    var list = plainRules()
    list.push({ days: draftDays.slice(), from: Model.formatTime(draftFrom), to: Model.formatTime(draftTo) })
    rulesEdited(list)
    adding = false
    draftDays = []
  }

  function remove(index) {
    var list = plainRules()
    list.splice(index, 1)
    rulesEdited(list)
  }

  Text {
    textFormat: Text.PlainText
    width: parent.width
    wrapMode: Text.Wrap
    text: root.activeUntil > 0 ? root.t("quiet.activeNow").arg(Model.timeOf(root.activeUntil))
      : root.rules.length === 0 ? root.t("quiet.empty") : root.t("quiet.explain")
    color: Commons.Color.popups.text
    opacity: 0.7
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
  }

  Repeater {
    model: root.rules

    Item {
      required property var modelData
      required property int index
      width: root.width
      height: removeButton.implicitHeight

      Text {
        textFormat: Text.PlainText
        anchors.left: parent.left
        anchors.right: removeButton.left
        anchors.verticalCenter: parent.verticalCenter
        elide: Text.ElideRight
        text: root.daysLabel(modelData.days) + "  " + modelData.from + "–" + modelData.to
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Button {
        id: removeButton
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        iconText: "󰅖"
        tooltipText: root.t("quiet.remove")
        onClicked: root.remove(index)
      }
    }
  }

  Button {
    visible: !root.adding
    iconText: "󰐕"
    text: root.t("quiet.add")
    bordered: true
    onClicked: root.adding = true
  }

  // ---- new window

  Column {
    visible: root.adding
    width: parent.width
    spacing: Style.space(6)

    Row {
      spacing: Style.space(3)
      Repeater {
        model: [1, 2, 3, 4, 5, 6, 7]
        Button {
          required property int modelData
          text: root.dayName(modelData)
          selected: root.draftDays.indexOf(modelData) !== -1
          bordered: true
          horizontalPadding: Style.space(6)
          onClicked: root.toggleDay(modelData)
        }
      }
    }

    Row {
      spacing: Style.space(6)

      TimeStepper {
        label: root.t("quiet.from")
        minutes: root.draftFrom
        onStepped: function(delta) { root.draftFrom = root.step(root.draftFrom, delta) }
      }
      TimeStepper {
        label: root.t("quiet.to")
        minutes: root.draftTo
        onStepped: function(delta) { root.draftTo = root.step(root.draftTo, delta) }
      }
    }

    Row {
      spacing: Style.space(6)
      Button {
        iconText: "󰄬"
        text: root.t("quiet.save")
        bordered: true
        enabled: root.draftValid
        opacity: enabled ? 1 : 0.5
        onClicked: root.add()
      }
      Button {
        text: root.t("quiet.cancel")
        bordered: true
        onClicked: { root.adding = false; root.draftDays = [] }
      }
    }
  }

  Button {
    width: parent.width
    leftAlign: true
    iconText: root.mode === "skip" ? "󰒭" : "󰔟"
    text: root.t(root.mode === "skip" ? "quiet.mode.skip" : "quiet.mode.postpone")
    tooltipText: root.t("quiet.mode.tooltip")
    onClicked: root.modeEdited(root.mode === "skip" ? "postpone" : "skip")
  }

  component TimeStepper: Row {
    id: stepper
    property string label: ""
    property int minutes: 0
    signal stepped(int delta)
    spacing: Style.space(2)

    Text {
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
      rightPadding: Style.space(2)
      text: stepper.label
      color: Commons.Color.popups.text
      opacity: 0.7
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }
    Button {
      text: "‹"
      onClicked: stepper.stepped(-15)
    }
    Text {
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
      text: Model.formatTime(stepper.minutes)
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.heading
      font.features: { "tnum": 1 }

      WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: function(event) { stepper.stepped(event.angleDelta.y > 0 ? 5 : -5) }
      }
    }
    Button {
      text: "›"
      onClicked: stepper.stepped(15)
    }
  }
}
