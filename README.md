# Break Lock

An [Omarchy](https://omarchy.org) bar widget that runs a pomodoro-style work
timer and **locks every screen for the break**. Not a reminder you can click
away: the break is a real Wayland session lock (`ext-session-lock`, the same
protocol the Omarchy lock screen uses), so nothing can be opened on top of it
and Hyprland keybindings are off until it ends.

The break ends when the timer runs out, or early with your login password
(**Emergency unlock** at the bottom of the screen) when something urgent comes
up. There is deliberately no command that ends a break. The password field shows
the active keyboard layout, Caps Lock and Num Lock.

- classic pomodoro cycle: 25 min work, 5 min breaks, a 15 min break every 4th
- a notification a minute before the lock, and the bar label turns urgent
- a ticking clock for the last 10 seconds before the lock and the last 5 before
  the unlock (nothing ticks for a break that quiet hours hold back)
- **quiet hours**: weekly windows (calls, meetings) when the screen never locks;
  a break that falls in one waits for its end, or is skipped
- everything is set from the widget's menu; no file editing needed
- the timer runs on the wall clock and survives shell restarts and sleep;
  a break that came due while the machine slept and would already be over
  counts as taken
- time spent at the regular lock screen counts as a break
- English and Russian

## Requirements

- Omarchy 4.x with `omarchy-shell`
- the stock `omarchy-lock-password` PAM service (part of Omarchy) for the
  emergency unlock
- `pw-play` (PipeWire, part of Omarchy) for the ticking

## Install

```bash
omarchy plugin add https://github.com/rame0/omarchy-plugin-break-lock.git --enable
```

The timer starts on its own. Left-click the widget for the menu, right-click
to pause or resume.

## Menu

- start / pause, restart the interval, stop, **break now**
- **Intervals**: work, short and long break, how often the long one comes,
  how early to warn, the ticking sound and how long it ticks, whether to start
  with the shell. Change with − / + or the mouse wheel; a new length applies
  from the next interval.
- **Quiet hours**: add a window (days, from, to), remove one with ×, and choose
  what happens to a break that falls in quiet hours: lock as soon as they end
  (default) or skip it. Quiet hours that begin during a break end the break.

Settings live in the widget's entry in `~/.config/omarchy/shell.json`, so they
can also be set from a terminal:

```bash
omarchy bar set rame0.breaklock workMinutes 50
omarchy bar set rame0.breaklock quietHours '[{"days":[3],"from":"15:00","to":"16:00"}]' --json
```

`days` are ISO weekdays, 1 = Monday … 7 = Sunday (or `"mon"` … `"sun"`); a
window may run past midnight.

## Command line

```bash
omarchy-shell rame0.breaklock status        # JSON
omarchy-shell rame0.breaklock start | pause | toggle | stop | restart | breakNow
omarchy-shell rame0.breaklock preview       # the break screen without locking; Esc closes
omarchy-shell rame0.breaklock.menu toggle [timer|quiet]   # open the menu, e.g. from a keybinding
```

## How it plays with the lock screen

Hyprland lets a second session lock take over a live one, and an unlock from
either clears the lock for both. So Break Lock never locks while the regular
lock screen is up, and if the regular lock (idle, say) takes over during a
break, the way back is the password, as with any lock. If the shell crashes
during a break, Hyprland shows its "lock failed" screen and the Omarchy lock
screen takes over with the password.

A break can still be escaped by switching to a text console
(Ctrl+Alt+F2): that is below anything a shell plugin can reach.

## Development

```bash
TZ=Europe/Moscow node tests/model-test.js
omarchy plugin validate .
```

The service is `keepLoaded`, so after changing it run `omarchy-restart-shell`
(not during a break: the lock would fall back to the password screen).

## Sounds

The ticks are two strikes cut from
[Alarm clock ticking](https://commons.wikimedia.org/wiki/File:Alarm_clock_ticking.ogg)
by ezwa, in the public domain (Wikimedia Commons).

## License

[MIT](LICENSE)
