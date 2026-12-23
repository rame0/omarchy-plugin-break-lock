import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Bar face of the break lock. The timer, the lock and the password live in
// Service.qml; this shows the time left, hands the service its settings and
// the lock screen's state, and offers the controls in a popup.
//
// Left click: popup. Right click: start / pause.
BarWidget {
  id: root
  moduleName: "rame0.breaklock"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property var service: bar && bar.shell
    ? (bar.shell.serviceFor("rame0.breaklock") || bar.shell.firstPartyServiceFor("rame0.breaklock"))
    : null
  readonly property string phase: service ? service.phase : "idle"
  readonly property double leftMs: service ? service.remainingMs : 0
  readonly property bool lastMinute: phase === "work" && leftMs <= 60000
  readonly property bool soon: phase === "work" && !!service && service.warned

  readonly property var widgetConfig: ({
    workMinutes: setting("workMinutes", Model.DEFAULTS.workMinutes),
    shortBreakMinutes: setting("shortBreakMinutes", Model.DEFAULTS.shortBreakMinutes),
    longBreakMinutes: setting("longBreakMinutes", Model.DEFAULTS.longBreakMinutes),
    longBreakEvery: setting("longBreakEvery", Model.DEFAULTS.longBreakEvery),
    warnSeconds: setting("warnSeconds", Model.DEFAULTS.warnSeconds),
    autoStart: setting("autoStart", Model.DEFAULTS.autoStart),
    sound: setting("sound", Model.DEFAULTS.sound),
    tickBeforeLock: setting("tickBeforeLock", Model.DEFAULTS.tickBeforeLock),
    tickBeforeUnlock: setting("tickBeforeUnlock", Model.DEFAULTS.tickBeforeUnlock),
    quietMode: setting("quietMode", Model.DEFAULTS.quietMode),
    quietHours: setting("quietHours", [])
  })
  onWidgetConfigChanged: if (service) service.configure(widgetConfig)
  onServiceChanged: if (service) { service.configure(widgetConfig); service.reportBarLocked(!!(bar && bar.sessionLocked)) }

  readonly property bool barSessionLocked: !!bar && bar.sessionLocked
  onBarSessionLockedChanged: if (service) service.reportBarLocked(barSessionLocked)

  property bool popupOpen: false
  property string openSection: ""
  function close() { popupOpen = false }

  // Settings are this widget's entry in shell.json; written back the way the
  // clock writes its format, so `omarchy bar set` and this popup agree.
  function saveSettings(patch) {
    var entry = { id: root.moduleName }
    for (var key in root.settings) if (key !== "id") entry[key] = root.settings[key]
    for (var p in patch) entry[p] = patch[p]
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  readonly property bool deferred: phase === "work" && !!service && service.deferred
  readonly property bool inQuiet: !!service && service.quiet.active

  readonly property string icon: deferred ? "󰏶"
    : phase === "work" ? "󰔟"
    : phase === "paused" ? "󱦠"
    : phase === "break" ? "󰅶"
    : "󰔛"

  readonly property string label: deferred ? strings.t("bar.until").arg(Model.timeOf(service.quiet.until))
    : phase === "work"
    ? (lastMinute ? Model.formatClock(leftMs) : strings.t("bar.minutes").arg(Model.minutesLeft(leftMs)))
    : phase === "paused" ? strings.t("bar.minutes").arg(Model.minutesLeft(leftMs))
    : phase === "break" ? Model.formatClock(leftMs)
    : ""

  Commons.Translations { id: strings; directory: String(Qt.resolvedUrl("i18n")).replace(/^[a-z]+:\/\//, "/").replace(/^\/+/, "/") }

  // omarchy-shell rame0.breaklock.menu toggle [timer|quiet]
  ShellIpc {
    target: "rame0.breaklock.menu"
    function open(section: string): void { root.openSection = section; root.popupOpen = true }
    function close(): void { root.popupOpen = false }
    function toggle(section: string): void { root.openSection = section; root.popupOpen = !root.popupOpen }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.vertical || root.label === "" ? root.icon : root.icon + " " + root.label
    active: root.soon
    tooltipText: root.deferred ? strings.t("tooltip.deferred")
      : root.phase === "idle" ? strings.t("tooltip.idle") : strings.t("tooltip.running")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) { if (root.service) root.service.toggle() }
      else root.popupOpen = !root.popupOpen
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: strings.t("popup.title")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        wrapMode: Text.Wrap
        text: root.deferred ? strings.t("popup.deferred").arg(Model.timeOf(root.service.quiet.until))
          : root.phase === "work" ? strings.t("popup.work").arg(Model.formatClock(root.leftMs))
          : root.phase === "paused" ? strings.t("popup.paused").arg(Model.formatClock(root.leftMs))
          : root.phase === "break" ? strings.t("popup.break").arg(Model.formatClock(root.leftMs))
          : strings.t("popup.idle")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.heading
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        wrapMode: Text.Wrap
        visible: !!root.service
        text: !root.service ? "" : strings.t("popup.cycle")
          .arg((root.service.completed % root.service.config.longBreakEvery) + 1)
          .arg(root.service.config.longBreakEvery)
          .arg(root.service.config.workMinutes)
          .arg(root.service.config.shortBreakMinutes)
          .arg(root.service.config.longBreakMinutes)
        color: Commons.Color.popups.text
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        wrapMode: Text.Wrap
        readonly property int count: root.service && root.service.emergencyDay === root.service.today() ? root.service.emergencyToday : 0
        visible: count > 0
        text: strings.tn("popup.emergencies", count).arg(count)
        color: Commons.Color.urgent
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      Row {
        spacing: Style.space(6)
        visible: !!root.service && root.phase !== "break"

        Button {
          iconText: root.phase === "work" ? "󰏤" : "󰐊"
          text: root.phase === "work" ? strings.t("action.pause") : root.phase === "paused" ? strings.t("action.resume") : strings.t("action.start")
          bordered: true
          onClicked: root.service.toggle()
        }
        Button {
          iconText: "󰜉"
          text: strings.t("action.restart")
          bordered: true
          visible: root.phase !== "idle"
          onClicked: root.service.restartWork()
        }
        Button {
          iconText: "󰓛"
          text: strings.t("action.stop")
          bordered: true
          visible: root.phase !== "idle"
          onClicked: root.service.stop()
        }
      }

      Button {
        visible: !!root.service && root.phase !== "break"
        iconText: "󰅶"
        text: strings.t("action.breakNow")
        bordered: true
        onClicked: { root.popupOpen = false; root.service.breakNow() }
      }

      Rectangle {
        width: parent.width
        height: 1
        color: Commons.Color.popups.text
        opacity: 0.15
      }

      Button {
        width: parent.width
        leftAlign: true
        iconText: root.openSection === "timer" ? "󰅀" : "󰅂"
        text: strings.t("settings.title")
        onClicked: root.openSection = root.openSection === "timer" ? "" : "timer"
      }

      TimerSettings {
        visible: root.openSection === "timer"
        width: parent.width
        strings: strings
        config: root.service ? root.service.config : Model.normalizeConfig({})
        onEdited: function(key, value) { var patch = {}; patch[key] = value; root.saveSettings(patch) }
      }

      Button {
        width: parent.width
        leftAlign: true
        iconText: root.openSection === "quiet" ? "󰅀" : "󰅂"
        text: strings.t("quiet.title") + (root.service && root.service.config.quietHours.length > 0 ? "  (" + root.service.config.quietHours.length + ")" : "")
        onClicked: root.openSection = root.openSection === "quiet" ? "" : "quiet"
      }

      QuietEditor {
        visible: root.openSection === "quiet"
        width: parent.width
        strings: strings
        rules: root.service ? root.service.config.quietHours : []
        mode: root.service ? root.service.config.quietMode : Model.DEFAULTS.quietMode
        activeUntil: root.inQuiet ? root.service.quiet.until : 0
        onRulesEdited: function(list) { root.saveSettings({ quietHours: list }) }
        onModeEdited: function(value) { root.saveSettings({ quietMode: value }) }
      }
    }
  }
}
