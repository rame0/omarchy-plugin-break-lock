import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// The break lock: a work/break timer that, when a break is due, takes the
// session lock (ext-session-lock, the same protocol as the lock screen) on
// every output until the break is over. Nothing but the clock or the user's
// password (the emergency unlock) ends it.
//
// Hyprland lets a second session lock take over a live one, and an unlock from
// either clears the session lock for both. So this service never locks while
// the normal lock screen is up, and when the normal lock takes over its break
// it leaves its own lock alone until the normal lock has been unlocked with
// the password.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string pluginId: "rame0.breaklock"
  readonly property string home: Quickshell.env("HOME")
  readonly property string userName: Quickshell.env("USER") || Quickshell.env("LOGNAME")
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state")) + "/omarchy"
  readonly property string statePath: stateDir + "/rame0.breaklock.json"

  property var config: Model.normalizeConfig({})
  property var pomo: Model.emptyState()
  property double now: Date.now()
  property bool restored: false

  readonly property string phase: pomo.phase
  readonly property string breakKind: pomo.breakKind
  readonly property int completed: pomo.completed
  readonly property double remainingMs: Model.remainingMs(pomo, now)
  readonly property double endsAt: pomo.endsAt
  readonly property bool warned: pomo.warned
  readonly property bool deferred: pomo.deferred
  // { active, since, until } for quiet hours at this second.
  readonly property var quiet: Model.quietAt(config.quietHours, now)

  // The normal lock screen, as the bar reports it (pushed by the widget) and
  // as `omarchy-shell lock status` answers while a break is on. Only its own
  // request and lock object count: its `secure` (and so `isLocked` and the
  // bar's sessionLocked) also turns true for this plugin's lock, since
  // Quickshell shares that state across the shell process.
  property bool mainLocked: false
  property double awaySince: 0

  // Our own session lock.
  property bool ownLock: false
  property bool takenOver: false
  property bool lockChecking: false

  // Keyboard state for the password field.
  property string keyboardLayout: ""
  property bool capsLock: false
  property bool numLock: false

  // Emergency unlock.
  property bool emergencyOpen: false
  property bool authenticating: false
  property string pendingPassword: ""
  property string enteredPassword: ""
  property int failedAttempts: 0
  property string emergencyDay: ""
  property int emergencyToday: 0

  property string lastEvent: "init"

  function log(event) {
    lastEvent = event
    console.log("[" + pluginId + "] " + event)
  }

  function today() {
    var d = new Date()
    return d.getFullYear() + "-" + (d.getMonth() + 1) + "-" + d.getDate()
  }

  // ---- settings

  function configure(raw) {
    var next = Model.normalizeConfig(raw)
    if (JSON.stringify(next) === JSON.stringify(config)) return
    config = next
    log("config " + JSON.stringify(next))
    if (restored && phase === "idle" && config.autoStart && !userStopped) start()
  }

  function readConfigFromShell() {
    var bar = shell && shell.barConfig ? shell.barConfig : null
    var layout = bar && bar.layout ? bar.layout : null
    if (!layout) return
    for (var section in layout) {
      var entries = layout[section]
      if (!Array.isArray(entries)) continue
      for (var i = 0; i < entries.length; i++)
        if (entries[i] && entries[i].id === pluginId) { configure(entries[i]); return }
    }
  }

  // ---- state transitions

  property bool userStopped: false

  function apply(next, reason) {
    pomo = next
    now = Date.now()
    if (reason) log(reason + " -> " + next.phase + (next.phase === "break" ? "/" + next.breakKind : ""))
    save()
    syncLock()
  }

  function advance() {
    now = Date.now()
    var r = Model.tick(pomo, config, now)
    if (r.events.length === 0 && r.state.warned === pomo.warned && r.state.deferred === pomo.deferred) return
    for (var i = 0; i < r.events.length; i++) handleEvent(r.events[i], r.state)
    apply(r.state, r.events.join(","))
  }

  function handleEvent(event, next) {
    if (event === "warn") {
      notify(strings.t("notify.soon.title"),
        strings.t("notify.soon.body").arg(Model.formatClock(next.endsAt - Date.now())), "normal")
    } else if (event === "breakEnd") {
      notify(strings.t("notify.back.title"),
        strings.t("notify.back.body").arg(config.workMinutes), "low")
    } else if (event === "deferred") {
      var q = Model.quietAt(config.quietHours, Date.now())
      notify(strings.t("notify.deferred.title"),
        strings.t(config.quietMode === "skip" ? "notify.deferred.skip" : "notify.deferred.body").arg(Model.timeOf(q.until)), "low")
    } else if (event === "warnDeferred") {
      notify(strings.t("notify.soon.title"),
        strings.t("notify.soon.body").arg(Model.formatClock(Model.quietAt(config.quietHours, Date.now()).until - Date.now())), "normal")
    } else if (event === "quietStart") {
      notify(strings.t("notify.quietStart.title"), strings.t("notify.quietStart.body"), "normal")
    } else if (event === "missedBreak") {
      log("break was due while away; counted as taken")
    }
  }

  function start() {
    userStopped = false
    if (phase === "paused") apply(Model.resume(pomo, config, Date.now()), "resume")
    else if (phase === "idle") apply(Model.startWork(pomo, config, Date.now()), "start")
  }

  function pause() {
    if (phase === "work") apply(Model.pause(pomo, Date.now()), "pause")
  }

  function toggle() {
    if (phase === "work") pause()
    else start()
  }

  function stop() {
    if (phase === "break") return
    userStopped = true
    apply(Model.stop(pomo), "stop")
  }

  function restartWork() {
    if (phase === "break") return
    userStopped = false
    apply(Model.startWork(pomo, config, Date.now()), "restart")
  }

  function breakNow() {
    if (phase === "break") return
    userStopped = false
    apply(Model.breakNow(pomo, config, Date.now()), "break-now")
  }

  function notify(title, body, urgency) {
    Quickshell.execDetached(["omarchy-notification-send", "-g", "󰔟", "-u", urgency || "normal", "--app-name", "Break lock", title, body])
  }

  // ---- the countdown ticks

  readonly property string soundDir: String(Qt.resolvedUrl("sounds")).replace(/^[a-z]+:\/\//, "/").replace(/^\/+/, "/")
  property int lastTick: 0

  // Milliseconds to the next lock or unlock, -1 when none is coming.
  readonly property double edgeMs: phase === "work" && deferred ? (quiet.active ? quiet.until - now : -1)
    : (phase === "work" || phase === "break") ? remainingMs : -1
  readonly property bool nearEdge: config.sound && edgeMs >= 0
    && edgeMs <= (Math.max(config.tickBeforeLock, config.tickBeforeUnlock) + 2) * 1000

  function checkTick() {
    var secs = Model.tickSecond(pomo, config, Date.now())
    if (secs > 0 && secs !== lastTick) playTick(secs)
    lastTick = secs
  }

  // Alternating tick and tock, the last second always a tick.
  function playTick(secs) {
    Quickshell.execDetached(["pw-play", soundDir + (secs % 2 ? "/tick.wav" : "/tock.wav")])
  }

  Timer {
    interval: 100
    repeat: true
    running: root.restored && root.nearEdge
    onTriggered: root.checkTick()
    onRunningChanged: if (!running) root.lastTick = 0
  }

  // ---- the lock

  function syncLock() {
    if (phase === "break") engageLock()
    else releaseLock()
  }

  // Lock only once a fresh answer says the normal lock is not up.
  function engageLock() {
    if (ownLock || lockChecking) return
    if (mainLocked) { log("break while the lock screen is up; not locking over it"); return }
    lockChecking = true
    lockCheck.running = true
  }

  // `omarchy-shell lock status` -> is the normal lock screen up?
  function mainLockFromStatus(text) {
    try {
      var s = JSON.parse(String(text || "").slice(0, 8192))
      return !!(s && (s.requested === true || s.sessionLocked === true))
    } catch (e) {
      return false
    }
  }

  // The bar's view counts only while this plugin holds no lock of its own.
  function reportBarLocked(value) {
    if (ownLock || phase === "break" || lockChecking) return
    if (mainLocked !== !!value) mainLocked = !!value
  }

  function lockCheckAnswered(text) {
    lockChecking = false
    var locked = mainLockFromStatus(text)
    if (locked) { mainLocked = true; log("lock screen is up; not locking over it"); return }
    if (phase !== "break" || ownLock) return
    resetEmergency()
    ownLock = true
    takenOver = false
    sessionLock.locked = true
    log("locked for break, " + Model.formatClock(remainingMs) + " left")
  }

  function releaseLock() {
    if (!ownLock) return
    if (takenOver && mainLocked) { log("break over under the lock screen; leaving it to the password"); return }
    ownLock = false
    takenOver = false
    resetEmergency()
    sessionLock.locked = false
    log("unlocked")
  }

  onMainLockedChanged: {
    var t = Date.now()
    if (mainLocked) {
      awaySince = t
      if (ownLock) { takenOver = true; log("lock screen took over the break") }
      return
    }
    // The normal lock was unlocked with the password.
    if (takenOver) {
      takenOver = false
      ownLock = false
      sessionLock.locked = false
      if (phase === "break") apply(Model.finishBreak(pomo, config, t), "unlocked-by-password")
    }
    if (awaySince > 0 && phase === "work") {
      var r = Model.noteAway(pomo, config, t - awaySince, t)
      if (r.counted) apply(r.state, "away " + Math.round((t - awaySince) / 60000) + "m counted as break")
    }
    awaySince = 0
  }

  // ---- emergency unlock

  function resetEmergency() {
    if (passwordPam.active) passwordPam.abort()
    emergencyOpen = false
    authenticating = false
    pendingPassword = ""
    enteredPassword = ""
    failedAttempts = 0
  }

  function submitPassword(value) {
    var password = String(value || "")
    if (!ownLock || authenticating || password.length === 0) return
    pendingPassword = password
    authenticating = true
    if (!passwordPam.start()) { passwordFailed(); return }
    Qt.callLater(respondToPrompt)
  }

  function respondToPrompt() {
    if (!authenticating || !passwordPam.active || !passwordPam.responseRequired) return
    passwordPam.respond(pendingPassword)
  }

  function passwordFailed() {
    if (!authenticating) return
    authenticating = false
    pendingPassword = ""
    enteredPassword = ""
    failedAttempts += 1
  }

  function emergencyUnlock() {
    authenticating = false
    pendingPassword = ""
    // The password is proven: whatever the lock bookkeeping thinks, let go.
    takenOver = false
    var day = today()
    if (emergencyDay !== day) { emergencyDay = day; emergencyToday = 0 }
    emergencyToday += 1
    apply(Model.finishBreak(pomo, config, Date.now()), "emergency-unlock")
  }

  PamContext {
    id: passwordPam
    config: "omarchy-lock-password"
    user: root.userName

    onResponseRequiredChanged: root.respondToPrompt()
    onPamMessage: root.respondToPrompt()
    onCompleted: function(result) {
      if (!root.authenticating) return
      if (result === PamResult.Success && root.ownLock) root.emergencyUnlock()
      else root.passwordFailed()
    }
    onError: function(error) { root.passwordFailed() }
  }

  Process {
    id: lockCheck
    command: ["omarchy-shell", "lock", "status"]
    stdout: StdioCollector { id: lockCheckOut }
    onExited: function(code) { root.lockCheckAnswered(code === 0 ? lockCheckOut.text : "") }
  }

  // While a break is on, keep asking: the bar may be gone with the lock up.
  Process {
    id: lockPoll
    command: ["omarchy-shell", "lock", "status"]
    stdout: StdioCollector { id: lockPollOut }
    onExited: function(code) {
      if (code !== 0) return
      var locked = root.mainLockFromStatus(lockPollOut.text)
      if (locked !== root.mainLocked) root.mainLocked = locked
    }
  }

  Process {
    id: keyboardProc
    command: ["hyprctl", "devices", "-j"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var keyboards = JSON.parse(String(text || "{}").slice(0, 262144)).keyboards || []
          var main = keyboards.find(function(k) { return k.main }) || keyboards[0]
          root.keyboardLayout = main ? String(main.active_keymap || "").slice(0, 64) : ""
          root.capsLock = keyboards.some(function(k) { return k.capsLock === true })
          root.numLock = main ? main.numLock === true : false
        } catch (e) {}
      }
    }
  }

  Timer {
    interval: 300
    repeat: true
    triggeredOnStart: true
    running: root.ownLock || root.previewVisible
    onTriggered: if (!keyboardProc.running) keyboardProc.running = true
  }

  Timer {
    interval: 3000
    repeat: true
    running: root.phase === "break" || root.ownLock
    onTriggered: if (!lockPoll.running) lockPoll.running = true
  }

  Timer {
    id: ticker
    interval: 1000
    repeat: true
    triggeredOnStart: true
    running: root.restored && (root.phase === "work" || root.phase === "break")
    onTriggered: root.advance()
  }

  WlSessionLock {
    id: sessionLock
    locked: false

    onLockStateChanged: root.log("session-locked=" + locked)

    WlSessionLockSurface {
      id: lockSurface
      Binding { target: lockSurface.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
      Binding { target: lockSurface.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }
      color: Commons.Color.background

      BreakView {
        anchors.fill: parent
        service: root
        strings: root.catalog
        interactive: root.ownLock
      }
    }
  }

  // A look at the break screen without locking anything: click or Esc closes.
  property bool previewVisible: false

  PanelWindow {
    id: previewWindow
    visible: root.previewVisible
    anchors { top: true; bottom: true; left: true; right: true }
    color: Commons.Color.background
    WlrLayershell.namespace: "rame0-breaklock-preview"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.previewVisible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore

    BreakView {
      anchors.fill: parent
      service: root
      strings: root.catalog
      preview: true
      interactive: true
      onCloseRequested: root.previewVisible = false
    }
  }

  // ---- persistence

  function save() {
    if (!restored) return
    stateFile.setText(JSON.stringify({
      version: 1,
      pomo: pomo,
      userStopped: userStopped,
      emergencyDay: emergencyDay,
      emergencyToday: emergencyToday
    }))
  }

  function restore(text) {
    var saved = null
    try { saved = JSON.parse(String(text || "").slice(0, 4096)) } catch (e) { saved = null }
    if (saved && typeof saved === "object") {
      pomo = Model.normalizeState(saved.pomo)
      userStopped = saved.userStopped === true
      emergencyDay = typeof saved.emergencyDay === "string" ? saved.emergencyDay.slice(0, 16) : ""
      emergencyToday = Math.max(0, Math.min(1000, Number(saved.emergencyToday) || 0))
    }
    restored = true
    now = Date.now()
    log("restored " + pomo.phase)
    if (phase === "idle" && config.autoStart && !userStopped) start()
    else { advance(); syncLock() }
  }

  FileView {
    id: stateFile
    path: root.statePath
    blockLoading: false
    printErrors: false
    atomicWrites: true
    onLoaded: if (!root.restored) root.restore(text())
    onLoadFailed: if (!root.restored) root.restore("")
  }

  // Handed to BreakView as root.catalog: inside the per-screen lock surface a
  // bare `strings: strings` resolves to BreakView's own (empty) property.
  readonly property var catalog: strings

  // A service is loaded from a qs:// URL, and Translations strips only file://.
  Commons.Translations { id: strings; directory: String(Qt.resolvedUrl("i18n")).replace(/^[a-z]+:\/\//, "/").replace(/^\/+/, "/") }

  onShellChanged: readConfigFromShell()

  Component.onCompleted: {
    Quickshell.execDetached(["mkdir", "-p", root.stateDir])
    readConfigFromShell()
  }

  ShellIpc {
    target: "rame0.breaklock"

    function status(): string {
      return JSON.stringify({
        phase: root.phase,
        breakKind: root.breakKind,
        remaining: Model.formatClock(root.remainingMs),
        endsAt: root.endsAt > 0 ? new Date(root.endsAt).toISOString() : "",
        completed: root.completed,
        deferred: root.deferred,
        quiet: root.quiet.active ? { since: new Date(root.quiet.since).toISOString(), until: new Date(root.quiet.until).toISOString() } : null,
        config: root.config,
        ownLock: root.ownLock,
        sessionLocked: sessionLock.locked,
        secure: sessionLock.secure,
        mainLocked: root.mainLocked,
        keyboard: { layout: root.keyboardLayout, capsLock: root.capsLock, numLock: root.numLock },
        takenOver: root.takenOver,
        emergencyToday: root.emergencyDay === root.today() ? root.emergencyToday : 0,
        lastEvent: root.lastEvent
      })
    }
    function start(): string { root.start(); return root.phase }
    function pause(): string { root.pause(); return root.phase }
    function toggle(): string { root.toggle(); return root.phase }
    function stop(): string { root.stop(); return root.phase }
    function restart(): string { root.restartWork(); return root.phase }
    function breakNow(): string { root.breakNow(); return root.phase }
    function preview(): string { root.previewVisible = true; return "ok" }
    function hidePreview(): string { root.previewVisible = false; return "ok" }
  }
}
