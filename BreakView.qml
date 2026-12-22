import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// What every output shows during a break: the time left, when the desktop
// comes back, and, behind a deliberate click, the password field that ends
// the break early.
Item {
  id: root

  property var service: null
  property var strings: null
  property bool interactive: true
  property bool preview: false

  signal closeRequested()

  readonly property bool fieldShown: !!service && service.emergencyOpen
  readonly property bool longBreak: !!service && service.breakKind === "long"
  readonly property double leftMs: !service ? 0
    : service.phase === "break" ? service.remainingMs
    : preview ? Model.breakMs(service.config, "short") : 0
  readonly property double backAt: service ? (preview && service.phase !== "break" ? service.now + leftMs : service.endsAt) : 0
  readonly property var formatLocale: Qt.locale(Commons.I18n.formatLocale)

  function t(key) { return strings ? strings.t(key) : key }

  function openField() {
    if (!service || !interactive) return
    service.emergencyOpen = true
    Qt.callLater(function() { passwordInput.forceActiveFocus() })
  }

  function closeField() {
    if (!service) return
    service.emergencyOpen = false
    service.enteredPassword = ""
    keyCatcher.forceActiveFocus()
  }

  Component.onCompleted: keyCatcher.forceActiveFocus()

  Rectangle {
    anchors.fill: parent
    color: Commons.Color.background
  }

  // Takes keys while the field is hidden: Esc closes a preview, Enter opens
  // the field. Anything else does nothing.
  Item {
    id: keyCatcher
    anchors.fill: parent
    focus: true
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape && root.preview) { root.closeRequested(); event.accepted = true; return }
      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { root.openField(); event.accepted = true; return }
      event.accepted = true
    }
  }

  MouseArea {
    anchors.fill: parent
    onClicked: {
      if (root.preview) root.closeRequested()
      else if (root.fieldShown) passwordInput.forceActiveFocus()
      else keyCatcher.forceActiveFocus()
    }
  }

  Text {
    textFormat: Text.PlainText
    anchors.top: parent.top
    anchors.topMargin: Style.space(48)
    anchors.horizontalCenter: parent.horizontalCenter
    text: root.service ? root.formatLocale.toString(new Date(root.service.now), "HH:mm") : ""
    color: Commons.Color.lock.placeholder
    font.family: Style.font.family
    font.pixelSize: Style.font.title
  }

  Column {
    id: center
    anchors.centerIn: parent
    anchors.verticalCenterOffset: -Style.space(40)
    spacing: Style.space(14)

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.longBreak ? "󱅻" : "󰅶"
      color: Commons.Color.accent
      font.family: Style.font.family
      font.pixelSize: Math.round(Style.font.heading * 3.2)
    }

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.t(root.longBreak ? "break.long" : "break.short")
      color: Commons.Color.lock.text
      font.family: Style.font.family
      font.pixelSize: Math.round(Style.font.heading * 1.4)
      font.bold: true
    }

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      text: Model.formatClock(root.leftMs)
      color: Commons.Color.lock.text
      font.family: Style.font.family
      font.pixelSize: Math.round(Style.font.heading * 5.5)
      font.bold: true
      font.features: { "tnum": 1 }
    }

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.t("break.backAt").arg(root.formatLocale.toString(new Date(root.backAt), "HH:mm"))
      color: Commons.Color.lock.placeholder
      font.family: Style.font.family
      font.pixelSize: Style.font.heading
    }

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      topPadding: Style.space(18)
      text: root.t(root.longBreak ? "break.hint.long" : "break.hint.short")
      color: Commons.Color.lock.placeholder
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.italic: true
    }
  }

  // ---- emergency unlock

  Item {
    id: emergency
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Style.space(64)
    width: Math.max(field.width, opener.implicitWidth)
    height: field.height + Style.space(40)

    // Keyboard layout, Caps Lock and Num Lock, above the field: a password
    // typed in the wrong layout looks exactly like a wrong password.
    Row {
      id: keyboardRow
      visible: root.fieldShown
      anchors.bottom: field.top
      anchors.bottomMargin: Style.space(14)
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: Style.space(22)

      Text {
        textFormat: Text.PlainText
        visible: !!root.service && root.service.keyboardLayout.length > 0
        text: "\uf11c  " + (root.service ? root.service.keyboardLayout : "")
        color: Commons.Color.lock.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Text {
        textFormat: Text.PlainText
        visible: !!root.service && root.service.capsLock
        text: "\uf023  Caps Lock"
        color: Commons.Color.lock.textError
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
      }

      Text {
        textFormat: Text.PlainText
        visible: !!root.service && root.service.numLock
        text: "Num Lock"
        color: Commons.Color.lock.placeholder
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }

    Text {
      id: opener
      textFormat: Text.PlainText
      visible: !root.fieldShown
      anchors.centerIn: parent
      text: "󱎛  " + root.t("emergency.open")
      color: openerMouse.containsMouse ? Commons.Color.lock.text : Commons.Color.lock.placeholder
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.underline: openerMouse.containsMouse

      MouseArea {
        id: openerMouse
        anchors.fill: parent
        anchors.margins: -Style.space(8)
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.openField()
      }
    }

    BorderSurface {
      id: field
      visible: root.fieldShown
      anchors.top: parent.top
      anchors.horizontalCenter: parent.horizontalCenter
      width: 381
      height: 58
      color: Commons.Color.lock.background
      borderSpec: root.service && root.service.failedAttempts > 0
        ? Border.surfaceSpec("lock", "border-error", Commons.Color.lock.borderError, 3, "border-alpha")
        : Border.surfaceSpec("lock", "border-active", Commons.Color.lock.borderActive, 3, "border-alpha")
      radius: Style.cornerRadius
      clip: true

      TextInput {
        id: passwordInput
        anchors.fill: parent
        anchors.leftMargin: field.borderLeft + 18
        anchors.rightMargin: field.borderRight + 18
        anchors.topMargin: field.borderTop
        anchors.bottomMargin: field.borderBottom
        verticalAlignment: TextInput.AlignVCenter
        horizontalAlignment: TextInput.AlignHCenter
        clip: true
        enabled: root.fieldShown && !(root.service && root.service.authenticating)
        echoMode: TextInput.Password
        passwordCharacter: "\u25CF"
        passwordMaskDelay: 0
        color: Commons.Color.lock.text
        selectionColor: Commons.Color.lock.selection
        font.family: Style.font.family
        font.pixelSize: Style.font.heading
        text: root.service ? root.service.enteredPassword : ""
        onTextEdited: if (root.service) root.service.enteredPassword = text

        onAccepted: {
          var value = text
          if (root.service) root.service.enteredPassword = ""
          if (root.preview) { root.closeField(); return }
          if (value.length > 0 && root.service) root.service.submitPassword(value)
        }

        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) { root.closeField(); event.accepted = true }
        }
      }

      Text {
        textFormat: Text.PlainText
        anchors.fill: passwordInput
        visible: passwordInput.text.length === 0
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        text: !root.service ? "" : root.service.authenticating ? root.t("emergency.checking")
          : root.service.failedAttempts > 0 ? root.t("emergency.failed").arg(root.service.failedAttempts)
          : root.t("emergency.placeholder")
        color: root.service && root.service.failedAttempts > 0 && !root.service.authenticating ? Commons.Color.lock.textError : Commons.Color.lock.placeholder
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.italic: !!root.service && root.service.failedAttempts > 0
      }
    }

    Text {
      textFormat: Text.PlainText
      visible: root.fieldShown
      anchors.top: field.bottom
      anchors.topMargin: Style.space(10)
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.t("emergency.hint")
      color: Commons.Color.lock.placeholder
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }
}
