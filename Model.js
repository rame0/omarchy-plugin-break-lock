// Pure timer logic for the break lock: no Qt, no clock of its own, so it runs
// under node (tests/model-test.js). Every function takes `now` in ms and returns
// a fresh state; the service owns the wall clock, the lock and the side effects.
//
// Times are wall-clock deadlines, not countdowns, so a suspend or a shell
// restart counts toward the phase that was running.

.pragma library

var DEFAULTS = {
  workMinutes: 25,
  shortBreakMinutes: 5,
  longBreakMinutes: 15,
  longBreakEvery: 4,
  warnSeconds: 60,
  autoStart: true,
  sound: true,
  tickBeforeLock: 10,
  tickBeforeUnlock: 5,
  quietMode: "postpone",
  quietHours: []
}

// Quiet hours: weekly windows when the screen never locks (calls, meetings).
// A rule is { days: [1..7] (ISO, 1 = Monday), from: "HH:MM", to: "HH:MM" };
// days may also be names ("mon") and a window may cross midnight.
var MAX_QUIET_RULES = 32
var DAY_NAMES = { mon: 1, tue: 2, wed: 3, thu: 4, fri: 5, sat: 6, sun: 7 }
var QUIET_MODES = ["postpone", "skip"]

var LIMITS = {
  workMinutes: [1, 600],
  shortBreakMinutes: [1, 120],
  longBreakMinutes: [1, 240],
  longBreakEvery: [1, 20],
  warnSeconds: [0, 600],
  tickBeforeLock: [0, 60],
  tickBeforeUnlock: [0, 60]
}

var PHASES = ["idle", "work", "paused", "break"]

function clampInt(value, lo, hi, fallback) {
  var n = Math.round(Number(value))
  if (!isFinite(n)) return fallback
  return Math.max(lo, Math.min(hi, n))
}

function normalizeConfig(raw) {
  var src = raw && typeof raw === "object" ? raw : {}
  var out = {}
  for (var key in LIMITS)
    out[key] = clampInt(src[key], LIMITS[key][0], LIMITS[key][1], DEFAULTS[key])
  out.autoStart = typeof src.autoStart === "boolean" ? src.autoStart : DEFAULTS.autoStart
  out.sound = typeof src.sound === "boolean" ? src.sound : DEFAULTS.sound
  out.quietMode = QUIET_MODES.indexOf(src.quietMode) !== -1 ? src.quietMode : DEFAULTS.quietMode
  out.quietHours = normalizeQuiet(src.quietHours)
  return out
}

function emptyState() {
  return { phase: "idle", endsAt: 0, remainingMs: 0, completed: 0, breakKind: "short", warned: false, deferred: false, startedAt: 0 }
}

function normalizeState(raw) {
  var s = emptyState()
  if (!raw || typeof raw !== "object") return s
  if (PHASES.indexOf(raw.phase) !== -1) s.phase = raw.phase
  s.endsAt = Math.max(0, Number(raw.endsAt) || 0)
  s.remainingMs = Math.max(0, Number(raw.remainingMs) || 0)
  s.completed = clampInt(raw.completed, 0, 1000, 0)
  s.breakKind = raw.breakKind === "long" ? "long" : "short"
  s.warned = raw.warned === true
  s.deferred = raw.deferred === true
  s.startedAt = Math.max(0, Number(raw.startedAt) || 0)
  if ((s.phase === "work" || s.phase === "break") && s.endsAt <= 0) s.phase = "idle"
  if (s.phase === "paused" && s.remainingMs <= 0) s.phase = "idle"
  return s
}

function copy(s) {
  return { phase: s.phase, endsAt: s.endsAt, remainingMs: s.remainingMs, completed: s.completed, breakKind: s.breakKind, warned: s.warned, deferred: !!s.deferred, startedAt: s.startedAt || 0 }
}

function workMs(cfg) { return cfg.workMinutes * 60000 }
function breakMs(cfg, kind) { return (kind === "long" ? cfg.longBreakMinutes : cfg.shortBreakMinutes) * 60000 }

// Which break follows the work interval that just finished, given how many
// intervals were finished before it.
function breakKindAfter(completedBefore, cfg) {
  return (completedBefore + 1) % cfg.longBreakEvery === 0 ? "long" : "short"
}

function startWork(s, cfg, now) {
  var n = copy(s)
  n.phase = "work"
  n.endsAt = now + workMs(cfg)
  n.remainingMs = 0
  n.warned = false
  n.deferred = false
  n.startedAt = now
  return n
}

function stop(s) {
  var n = emptyState()
  n.completed = 0
  return n
}

function pause(s, now) {
  if (s.phase !== "work") return copy(s)
  var n = copy(s)
  n.phase = "paused"
  n.deferred = false
  n.remainingMs = Math.max(1000, s.endsAt - now)
  n.endsAt = 0
  return n
}

function resume(s, cfg, now) {
  if (s.phase !== "paused") return copy(s)
  var n = copy(s)
  n.phase = "work"
  n.endsAt = now + s.remainingMs
  n.remainingMs = 0
  n.warned = n.endsAt - now <= cfg.warnSeconds * 1000 ? s.warned : false
  return n
}

function startBreak(s, cfg, now, kind, from) {
  var n = copy(s)
  n.phase = "break"
  n.breakKind = kind
  n.endsAt = (from || now) + breakMs(cfg, kind)
  n.remainingMs = 0
  n.warned = false
  n.deferred = false
  n.startedAt = now
  return n
}

// Start the next break right away (from the bar, or "break now" over IPC).
function breakNow(s, cfg, now) {
  var kind = breakKindAfter(s.completed, cfg)
  var n = startBreak(s, cfg, now, kind, now)
  n.completed = s.completed + 1
  return n
}

// The break is over, by the clock or by the password; work starts again.
function finishBreak(s, cfg, now) {
  var n = startWork(s, cfg, now)
  if (s.breakKind === "long") n.completed = 0
  return n
}

// The user was away (screen locked by the normal lock, or the machine
// asleep) for awayMs while working. Long enough for a break counts as one.
function noteAway(s, cfg, awayMs, now) {
  if (s.phase !== "work") return { state: copy(s), counted: false }
  if (awayMs < breakMs(cfg, "short")) return { state: copy(s), counted: false }
  var n = startWork(s, cfg, now)
  n.completed = awayMs >= breakMs(cfg, "long") ? 0 : s.completed
  return { state: n, counted: true }
}

// Advance by the clock. events: "warn", "breakStart", "breakEnd",
// "missedBreak", "deferred", "warnDeferred", "skipped", "quietStart".
function tick(s, cfg, now) {
  var events = []
  var n = copy(s)
  var rules = cfg.quietHours || []

  if (n.phase === "work") {
    var left = n.endsAt - now
    if (left > 0) {
      // A break that will land in quiet hours is warned about when they end.
      if (!n.warned && cfg.warnSeconds > 0 && left <= cfg.warnSeconds * 1000 && !quietAt(rules, n.endsAt).active) {
        n.warned = true
        events.push("warn")
      }
      return { state: n, events: events }
    }

    var quiet = quietAt(rules, now)
    if (quiet.active) {
      if (!n.deferred) {
        n.deferred = true
        n.warned = false
        events.push("deferred")
      }
      if (cfg.quietMode === "postpone" && !n.warned && cfg.warnSeconds > 0 && quiet.until - now <= cfg.warnSeconds * 1000) {
        n.warned = true
        events.push("warnDeferred")
      }
      return { state: n, events: events }
    }

    var kind = breakKindAfter(n.completed, cfg)
    var completed = n.completed + 1

    if (n.deferred) {
      if (cfg.quietMode === "skip") {
        n = startWork(n, cfg, now)
        n.completed = kind === "long" ? 0 : completed
        events.push("skipped")
        return { state: n, events: events }
      }
      n = startBreak(n, cfg, now, kind, now)
      n.completed = completed
      events.push("breakStart")
      return { state: n, events: events }
    }

    // The break was due while the machine slept or the shell was down; if it
    // would already be over, the user had it.
    if (now - n.endsAt >= breakMs(cfg, kind)) {
      n = startWork(n, cfg, now)
      n.completed = kind === "long" ? 0 : completed
      events.push("missedBreak")
      return { state: n, events: events }
    }
    n = startBreak(n, cfg, now, kind, n.endsAt)
    n.completed = completed
    events.push("breakStart")
    return { state: n, events: events }
  }

  if (n.phase === "break") {
    // Quiet hours that began during the break end it: the call comes first.
    // A break taken by hand inside quiet hours is left alone.
    var q = quietAt(rules, now)
    if (q.active && q.since > n.startedAt) {
      n = finishBreak(n, cfg, now)
      events.push("quietStart")
    } else if (now >= n.endsAt) {
      n = finishBreak(n, cfg, now)
      events.push("breakEnd")
    }
  }

  return { state: n, events: events }
}

// ---- the countdown ticks

// Whole seconds until the screen actually locks or unlocks, when that is
// within the configured tick window; 0 otherwise. A break that will land in
// quiet hours does not lock, so nothing ticks for it; a postponed break locks
// when the quiet hours end, and that is what ticks.
function tickSecond(s, cfg, now) {
  if (!cfg.sound) return 0
  var target = 0
  var window = 0
  var rules = cfg.quietHours || []
  if (s.phase === "work") {
    window = cfg.tickBeforeLock
    if (s.deferred) {
      if (cfg.quietMode !== "postpone") return 0
      var q = quietAt(rules, now)
      if (!q.active) return 0
      target = q.until
    } else {
      if (quietAt(rules, s.endsAt).active) return 0
      target = s.endsAt
    }
  } else if (s.phase === "break") {
    window = cfg.tickBeforeUnlock
    target = s.endsAt
    // Quiet hours that begin before the end cut the break short instead.
    var qb = quietAt(rules, target - 1)
    if (qb.active && qb.since > s.startedAt) return 0
  } else {
    return 0
  }
  var left = target - now
  if (window <= 0 || left <= 0) return 0
  var secs = Math.ceil(left / 1000)
  return secs <= window ? secs : 0
}

// ---- quiet hours

function parseTime(value) {
  var m = /^([01]?\d|2[0-3]):([0-5]\d)$/.exec(String(value || "").trim())
  return m ? Number(m[1]) * 60 + Number(m[2]) : -1
}

function formatTime(minutes) {
  var v = ((Math.round(minutes) % 1440) + 1440) % 1440
  return pad2(Math.floor(v / 60)) + ":" + pad2(v % 60)
}

// "15:30" for a moment in local time.
function timeOf(ms) {
  var d = new Date(ms)
  return formatTime(d.getHours() * 60 + d.getMinutes())
}

function parseDay(value) {
  if (typeof value === "number") return value >= 1 && value <= 7 && value === Math.floor(value) ? value : 0
  var key = String(value || "").trim().toLowerCase().slice(0, 3)
  return DAY_NAMES[key] || 0
}

function normalizeQuiet(raw) {
  var out = []
  if (!Array.isArray(raw)) return out
  for (var i = 0; i < raw.length && out.length < MAX_QUIET_RULES; i++) {
    var r = raw[i]
    if (!r || typeof r !== "object") continue
    var from = parseTime(r.from)
    var to = parseTime(r.to)
    if (from < 0 || to < 0 || from === to) continue
    var days = []
    var src = Array.isArray(r.days) ? r.days : []
    for (var j = 0; j < src.length && j < 7; j++) {
      var d = parseDay(src[j])
      if (d && days.indexOf(d) === -1) days.push(d)
    }
    if (days.length === 0) continue
    days.sort(function(a, b) { return a - b })
    out.push({ days: days, from: formatTime(from), to: formatTime(to) })
  }
  return out
}

// ISO weekday of a local date: 1 = Monday ... 7 = Sunday.
function isoDay(date) {
  var d = date.getDay()
  return d === 0 ? 7 : d
}

// Occurrences of a rule that could cover `now`: one starting today, and one
// that started yesterday and runs past midnight.
function windowsAround(rule, now) {
  var out = []
  var from = parseTime(rule.from)
  var to = parseTime(rule.to)
  var base = new Date(now)
  for (var offset = -1; offset <= 0; offset++) {
    var day = new Date(base.getFullYear(), base.getMonth(), base.getDate() + offset)
    if (rule.days.indexOf(isoDay(day)) === -1) continue
    var start = new Date(day.getFullYear(), day.getMonth(), day.getDate(), Math.floor(from / 60), from % 60).getTime()
    var endDay = to > from ? 0 : 1
    var end = new Date(day.getFullYear(), day.getMonth(), day.getDate() + endDay, Math.floor(to / 60), to % 60).getTime()
    out.push({ start: start, end: end })
  }
  return out
}

// { active, since, until }: whether `now` is in quiet hours, when that
// stretch began, and when it ends, with back-to-back windows joined.
function quietAt(rules, now) {
  var result = { active: false, since: 0, until: 0 }
  if (!rules || rules.length === 0) return result
  var t = now
  for (var guard = 0; guard < 16; guard++) {
    var extended = false
    for (var i = 0; i < rules.length; i++) {
      var ws = windowsAround(rules[i], t)
      for (var k = 0; k < ws.length; k++) {
        if (!(ws[k].start <= t && t < ws[k].end)) continue
        if (guard === 0 && (!result.active || ws[k].start < result.since)) result.since = ws[k].start
        result.active = true
        if (ws[k].end > result.until) { result.until = ws[k].end; extended = true }
      }
    }
    if (!extended) break
    t = result.until
  }
  return result
}

function remainingMs(s, now) {
  if (s.phase === "paused") return s.remainingMs
  if (s.phase === "work" || s.phase === "break") return Math.max(0, s.endsAt - now)
  return 0
}

function pad2(n) { return (n < 10 ? "0" : "") + n }

// 1:05:09, 25:00, 0:42
function formatClock(ms) {
  var total = Math.max(0, Math.ceil(ms / 1000))
  var h = Math.floor(total / 3600)
  var m = Math.floor((total % 3600) / 60)
  var sec = total % 60
  return h > 0 ? h + ":" + pad2(m) + ":" + pad2(sec) : m + ":" + pad2(sec)
}

// Whole minutes left, rounded up: what the bar shows while working.
function minutesLeft(ms) {
  return Math.max(0, Math.ceil(ms / 60000))
}
