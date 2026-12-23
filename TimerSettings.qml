import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Timer lengths in the popup: one row per setting with − and + (the wheel
// steps too). Each change is written to shell.json at once; a running
// interval keeps its end, the new lengths apply from the next one.
Column {
  id: root

  property var strings: null
  property var config: Model.normalizeConfig({})

  signal edited(string key, var value)

  spacing: Style.space(4)

  function t(key) { return strings ? strings.t(key) : key }

  function change(key, delta) {
    var lim = Model.LIMITS[key]
    var next = Math.max(lim[0], Math.min(lim[1], (config[key] || 0) + delta))
    if (next !== config[key]) edited(key, next)
  }

  Stepper { key: "workMinutes"; label: root.t("settings.work"); unit: root.t("settings.min"); step: 5 }
  Stepper { key: "shortBreakMinutes"; label: root.t("settings.short"); unit: root.t("settings.min"); step: 1 }
  Stepper { key: "longBreakMinutes"; label: root.t("settings.long"); unit: root.t("settings.min"); step: 5 }
  Stepper { key: "longBreakEvery"; label: root.t("settings.every"); unit: root.t("settings.intervals"); step: 1 }
  Stepper { key: "warnSeconds"; label: root.t("settings.warn"); unit: root.t("settings.sec"); step: 15 }

  Button {
    width: root.width
    leftAlign: true
    iconText: root.config.sound ? "󰄲" : "󰄱"
    text: root.t("settings.sound")
    onClicked: root.edited("sound", !root.config.sound)
  }
  Stepper { key: "tickBeforeLock"; label: root.t("settings.tickLock"); unit: root.t("settings.sec"); step: 1; visible: root.config.sound }
  Stepper { key: "tickBeforeUnlock"; label: root.t("settings.tickUnlock"); unit: root.t("settings.sec"); step: 1; visible: root.config.sound }

  Button {
    width: root.width
    leftAlign: true
    iconText: root.config.autoStart ? "󰄲" : "󰄱"
    text: root.t("settings.autoStart")
    onClicked: root.edited("autoStart", !root.config.autoStart)
  }

  component Stepper: Item {
    id: row
    property string key: ""
    property string label: ""
    property string unit: ""
    property int step: 1
    readonly property int value: root.config[key] || 0

    width: root.width
    height: plus.implicitHeight

    Text {
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.right: controls.left
      anchors.verticalCenter: parent.verticalCenter
      elide: Text.ElideRight
      text: row.label
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    Row {
      id: controls
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(2)

      Button {
        text: "−"
        enabled: row.value > Model.LIMITS[row.key][0]
        opacity: enabled ? 1 : 0.4
        onClicked: root.change(row.key, -row.step)
      }
      Text {
        textFormat: Text.PlainText
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(64)
        horizontalAlignment: Text.AlignHCenter
        text: row.unit ? row.value + " " + row.unit : String(row.value)
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
        font.features: { "tnum": 1 }

        WheelHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          onWheel: function(event) { root.change(row.key, event.angleDelta.y > 0 ? 1 : -1) }
        }
      }
      Button {
        id: plus
        text: "+"
        enabled: row.value < Model.LIMITS[row.key][1]
        opacity: enabled ? 1 : 0.4
        onClicked: root.change(row.key, row.step)
      }
    }
  }
}
