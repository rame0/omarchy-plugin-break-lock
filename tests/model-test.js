// node tests/model-test.js
const fs = require("fs")
const path = require("path")
const vm = require("vm")
const assert = require("assert")

const src = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8").replace(/^\.pragma library$/m, "")
const M = {}
vm.createContext(M)
vm.runInContext(src, M)

const MIN = 60000
const cfg = M.normalizeConfig({})
let failures = 0
function test(name, fn) {
  try { fn(); console.log("ok   " + name) } catch (e) { failures++; console.log("FAIL " + name + "\n     " + e.message) }
}

test("defaults are classic pomodoro", () => {
  assert.strictEqual(cfg.workMinutes, 25)
  assert.strictEqual(cfg.shortBreakMinutes, 5)
  assert.strictEqual(cfg.longBreakMinutes, 15)
  assert.strictEqual(cfg.longBreakEvery, 4)
})

test("config is clamped and junk falls back", () => {
  const c = M.normalizeConfig({ workMinutes: "abc", shortBreakMinutes: 0, longBreakMinutes: 9999, autoStart: "yes" })
  assert.strictEqual(c.workMinutes, 25)
  assert.strictEqual(c.shortBreakMinutes, 1)
  assert.strictEqual(c.longBreakMinutes, 240)
  assert.strictEqual(c.autoStart, true)
})

test("work -> warn -> break -> work", () => {
  let s = M.startWork(M.emptyState(), cfg, 0)
  let r = M.tick(s, cfg, 24 * MIN)
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["warn"]))
  r = M.tick(r.state, cfg, 24 * MIN + 1000)
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify([]))
  r = M.tick(r.state, cfg, 25 * MIN + 500)
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["breakStart"]))
  assert.strictEqual(r.state.phase, "break")
  assert.strictEqual(r.state.breakKind, "short")
  assert.strictEqual(r.state.endsAt, 30 * MIN)
  assert.strictEqual(r.state.completed, 1)
  r = M.tick(r.state, cfg, 30 * MIN)
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["breakEnd"]))
  assert.strictEqual(r.state.phase, "work")
  assert.strictEqual(r.state.endsAt, 55 * MIN)
})

test("every fourth break is long, then the count resets", () => {
  let s = M.startWork(M.emptyState(), cfg, 0)
  let now = 0
  const kinds = []
  for (let i = 0; i < 5; i++) {
    now = s.endsAt
    let r = M.tick(s, cfg, now)
    kinds.push(r.state.breakKind)
    now = r.state.endsAt
    s = M.tick(r.state, cfg, now).state
  }
  assert.deepStrictEqual([...kinds], ["short", "short", "short", "long", "short"])
  assert.strictEqual(s.completed, 1)
})

test("a break due during a long suspend counts as taken", () => {
  let s = M.startWork(M.emptyState(), cfg, 0)
  let r = M.tick(s, cfg, 25 * MIN + 6 * MIN)
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["missedBreak"]))
  assert.strictEqual(r.state.phase, "work")
  assert.strictEqual(r.state.endsAt, 31 * MIN + 25 * MIN)
})

test("a break due during a short suspend still locks for what is left", () => {
  let s = M.startWork(M.emptyState(), cfg, 0)
  let r = M.tick(s, cfg, 27 * MIN)
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["breakStart"]))
  assert.strictEqual(r.state.endsAt, 30 * MIN)
})

test("pause keeps the remaining time; resume continues it", () => {
  let s = M.startWork(M.emptyState(), cfg, 0)
  s = M.pause(s, 10 * MIN)
  assert.strictEqual(s.phase, "paused")
  assert.strictEqual(M.remainingMs(s, 99 * MIN), 15 * MIN)
  s = M.resume(s, cfg, 100 * MIN)
  assert.strictEqual(s.endsAt, 115 * MIN)
})

test("pause outside work does nothing", () => {
  let s = M.startBreak(M.emptyState(), cfg, 0, "short")
  assert.strictEqual(M.pause(s, 1000).phase, "break")
})

test("being away for a break's length restarts work", () => {
  let s = M.startWork(M.emptyState(), cfg, 0)
  s.completed = 2
  let r = M.noteAway(s, cfg, 3 * MIN, 10 * MIN)
  assert.strictEqual(r.counted, false)
  r = M.noteAway(s, cfg, 5 * MIN, 10 * MIN)
  assert.strictEqual(r.counted, true)
  assert.strictEqual(r.state.endsAt, 35 * MIN)
  assert.strictEqual(r.state.completed, 2)
  r = M.noteAway(s, cfg, 20 * MIN, 10 * MIN)
  assert.strictEqual(r.state.completed, 0)
})

test("break now uses the next break kind", () => {
  let s = M.startWork(M.emptyState(), cfg, 0)
  s.completed = 3
  s = M.breakNow(s, cfg, 1000)
  assert.strictEqual(s.breakKind, "long")
  assert.strictEqual(s.endsAt, 1000 + 15 * MIN)
  s = M.finishBreak(s, cfg, 2000)
  assert.strictEqual(s.completed, 0)
})

test("saved state is validated", () => {
  assert.strictEqual(M.normalizeState(null).phase, "idle")
  assert.strictEqual(M.normalizeState({ phase: "break", endsAt: 0 }).phase, "idle")
  assert.strictEqual(M.normalizeState({ phase: "evil", endsAt: 5 }).phase, "idle")
  assert.strictEqual(M.normalizeState({ phase: "break", endsAt: 5, breakKind: "x" }).breakKind, "short")
})

test("clock formatting", () => {
  assert.strictEqual(M.formatClock(25 * MIN), "25:00")
  assert.strictEqual(M.formatClock(42000), "0:42")
  assert.strictEqual(M.formatClock(41001), "0:42")
  assert.strictEqual(M.formatClock(3909000), "1:05:09")
  assert.strictEqual(M.minutesLeft(24 * MIN + 1), 25)
})

// ---- quiet hours (run with TZ=Europe/Moscow; dates are local)
const at = (y, mo, d, h, mi) => new Date(y, mo - 1, d, h, mi).getTime()
// 2026-12-23 is a Wednesday
const quietCfg = M.normalizeConfig({ quietHours: [{ days: [3], from: "15:00", to: "15:30" }] })

test("quiet rules are validated", () => {
  const q = M.normalizeQuiet([
    { days: ["wed", 3, 9, "xx"], from: "15:00", to: "15:30" },
    { days: [1], from: "25:00", to: "26:00" },
    { days: [], from: "10:00", to: "11:00" },
    { days: [1], from: "10:00", to: "10:00" },
    "junk"
  ])
  assert.strictEqual(JSON.stringify(q), JSON.stringify([{ days: [3], from: "15:00", to: "15:30" }]))
})

test("quietAt: inside, outside, other day", () => {
  assert.strictEqual(M.quietAt(quietCfg.quietHours, at(2026, 12, 23, 15, 10)).active, true)
  assert.strictEqual(M.quietAt(quietCfg.quietHours, at(2026, 12, 23, 15, 10)).until, at(2026, 12, 23, 15, 30))
  assert.strictEqual(M.quietAt(quietCfg.quietHours, at(2026, 12, 23, 15, 30)).active, false)
  assert.strictEqual(M.quietAt(quietCfg.quietHours, at(2026, 12, 23, 14, 59)).active, false)
  assert.strictEqual(M.quietAt(quietCfg.quietHours, at(2026, 12, 24, 15, 10)).active, false)
})

test("quietAt: window across midnight and back-to-back windows", () => {
  const rules = M.normalizeQuiet([{ days: [3], from: "23:00", to: "01:00" }, { days: [4], from: "01:00", to: "02:00" }])
  const q = M.quietAt(rules, at(2026, 12, 24, 0, 30))
  assert.strictEqual(q.active, true)
  assert.strictEqual(q.since, at(2026, 12, 23, 23, 0))
  assert.strictEqual(q.until, at(2026, 12, 24, 2, 0))
})

test("break due in quiet hours is postponed to their end", () => {
  let s = M.startWork(M.emptyState(), quietCfg, at(2026, 12, 23, 14, 50))
  let r = M.tick(s, quietCfg, at(2026, 12, 23, 15, 14))
  assert.strictEqual(JSON.stringify(r.events), "[]")      // no "locks in 1 min" warning
  r = M.tick(r.state, quietCfg, at(2026, 12, 23, 15, 15))
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["deferred"]))
  assert.strictEqual(r.state.phase, "work")
  r = M.tick(r.state, quietCfg, at(2026, 12, 23, 15, 29))
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["warnDeferred"]))
  r = M.tick(r.state, quietCfg, at(2026, 12, 23, 15, 30))
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["breakStart"]))
  assert.strictEqual(r.state.endsAt, at(2026, 12, 23, 15, 35))
})

test("postponed break is not mistaken for one missed while asleep", () => {
  let s = M.startWork(M.emptyState(), quietCfg, at(2026, 12, 23, 14, 30))
  let r = M.tick(s, quietCfg, at(2026, 12, 23, 15, 1))
  r = M.tick(r.state, quietCfg, at(2026, 12, 23, 15, 30))
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["breakStart"]))
})

test("skip mode drops the break and starts a fresh interval", () => {
  const cfg = M.normalizeConfig({ quietMode: "skip", quietHours: quietCfg.quietHours })
  let s = M.startWork(M.emptyState(), cfg, at(2026, 12, 23, 14, 50))
  let r = M.tick(s, cfg, at(2026, 12, 23, 15, 15))
  r = M.tick(r.state, cfg, at(2026, 12, 23, 15, 30))
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["skipped"]))
  assert.strictEqual(r.state.endsAt, at(2026, 12, 23, 15, 55))
})

test("quiet hours starting during a break end it", () => {
  let s = M.startBreak(M.emptyState(), quietCfg, at(2026, 12, 23, 14, 58), "short")
  let r = M.tick(s, quietCfg, at(2026, 12, 23, 15, 0))
  assert.strictEqual(JSON.stringify(r.events), JSON.stringify(["quietStart"]))
  assert.strictEqual(r.state.phase, "work")
})

test("a break taken by hand inside quiet hours stays", () => {
  let s = M.breakNow(M.startWork(M.emptyState(), quietCfg, 0), quietCfg, at(2026, 12, 23, 15, 5))
  let r = M.tick(s, quietCfg, at(2026, 12, 23, 15, 6))
  assert.strictEqual(r.state.phase, "break")
})

test("ticks: last 10 s before the lock, last 5 s before the unlock", () => {
  const cfg = M.normalizeConfig({})
  const s = M.startWork(M.emptyState(), cfg, 0)
  const end = s.endsAt
  assert.strictEqual(M.tickSecond(s, cfg, end - 11000), 0)
  assert.strictEqual(M.tickSecond(s, cfg, end - 10000), 10)
  assert.strictEqual(M.tickSecond(s, cfg, end - 9500), 10)
  assert.strictEqual(M.tickSecond(s, cfg, end - 500), 1)
  assert.strictEqual(M.tickSecond(s, cfg, end), 0)
  const b = M.startBreak(s, cfg, end, "short")
  assert.strictEqual(M.tickSecond(b, cfg, b.endsAt - 6000), 0)
  assert.strictEqual(M.tickSecond(b, cfg, b.endsAt - 5000), 5)
  assert.strictEqual(M.tickSecond(b, cfg, b.endsAt - 1), 1)
})

test("ticks: off with sound off, paused, or a zero window", () => {
  const s = M.startWork(M.emptyState(), M.normalizeConfig({}), 0)
  assert.strictEqual(M.tickSecond(s, M.normalizeConfig({ sound: false }), s.endsAt - 3000), 0)
  assert.strictEqual(M.tickSecond(s, M.normalizeConfig({ tickBeforeLock: 0 }), s.endsAt - 3000), 0)
  assert.strictEqual(M.tickSecond(M.pause(s, 1000), M.normalizeConfig({}), s.endsAt - 3000), 0)
})

test("ticks: none for a break due in quiet hours, then before they end", () => {
  let s = M.startWork(M.emptyState(), quietCfg, at(2026, 12, 23, 14, 40))
  assert.strictEqual(M.tickSecond(s, quietCfg, s.endsAt - 3000), 0)
  const r = M.tick(s, quietCfg, at(2026, 12, 23, 15, 10))
  assert.strictEqual(r.state.deferred, true)
  assert.strictEqual(M.tickSecond(r.state, quietCfg, at(2026, 12, 23, 15, 30) - 4000), 4)
  const skip = M.normalizeConfig({ quietMode: "skip", quietHours: quietCfg.quietHours })
  assert.strictEqual(M.tickSecond(r.state, skip, at(2026, 12, 23, 15, 30) - 4000), 0)
})

test("ticks: none before quiet hours cut a break short", () => {
  const s = M.startBreak(M.emptyState(), quietCfg, at(2026, 12, 23, 14, 56), "short")
  assert.strictEqual(M.tickSecond(s, quietCfg, s.endsAt - 2000), 0)
})

if (failures) { console.log(failures + " failed"); process.exit(1) }
console.log("all passed")
