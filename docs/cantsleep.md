# cantsleep

Wind-down mode for macOS. One switch applies four effects and reverses them:

| Effect | Mechanism |
| --- | --- |
| Analog menu bar clock | `defaults write com.apple.menuextra.clock IsAnalog` |
| Night Shift on | delegates to `bin/nshift` |
| Focus on | runs a Shortcut you create (see below) |
| Screen dimmed | `bin/brightness-helper.swift`, restoring the entry level |

```bash
cantsleep                    # toggle
cantsleep on                 # enter wind-down
cantsleep on --brightness 15 # enter, dimming harder
cantsleep off                # leave, restoring brightness
cantsleep status             # inspect without changing anything
```

Each effect is independent. If one is unavailable, `cantsleep` reports it and
skips it; the rest still apply. Use `--no-nightshift`, `--no-dnd`, or
`--no-brightness` to opt out of individual effects.

## Focus setup (one-time, manual)

macOS has no supported command-line interface for Do Not Disturb / Focus. The
`~/Library/DoNotDisturb/DB/Assertions.json` write trick is unreliable on
current macOS — it fights iCloud Focus sync and can silently revert — so
`cantsleep` instead runs Shortcuts you own. A shortcut is a fixed action list
rather than a toggle, so this needs two of them.

In the **Shortcuts** app, create:

1. **`Wind Down On`** — one action: *Set Focus* → turn **On**, choose your
   Focus (e.g. Do Not Disturb), **Until Turned Off**.
2. **`Wind Down Off`** — one action: *Set Focus* → turn **Off**.

Names must match exactly; `cantsleep` looks them up by exact name and skips
Focus with a warning if they are missing. To use different names:

```bash
export CANTSLEEP_FOCUS_ON="My Focus On"
export CANTSLEEP_FOCUS_OFF="My Focus Off"
```

Verify they are visible to the CLI:

```bash
shortcuts list | grep 'Wind Down'
```

The first `shortcuts run` may prompt for permission.

## Night Shift

`cantsleep` records Night Shift's state on entry and restores it on exit. If the
Night Shift schedule switched in between (on at sunset, off at sunrise), exit
follows the schedule instead: enter at night, leave in the morning, and the
screen is not left warm.

`nshift info` prints the raw fields:

- **`enabled`**: the tint itself. Control Center, the schedule and `nshift` all
  flip this one.
- **`active`**: a master gate, normally on. Never write it: turning it off
  disables Night Shift everywhere, Control Center included.
- **`scheduled`**: what the schedule wants right now, `none` without one.

### CBBlueLightStatus layout

`getBlueLightStatus:` writes a **40-byte** struct. The helper reads it through
a raw 64-byte buffer at explicit offsets rather than mirroring it as a Swift
struct, because an under-sized mirror is overflowed on every call. This was a
real bug: the previous 32-byte `CBStatus` mirror overflowed by 8 bytes each
time, and a probe reading the status twice crashed reliably in
`__CFBasicHashRehash` from the resulting heap corruption.

Offsets, confirmed by sentinel-probing the live framework:

| Offset | Field | Notes |
| --- | --- | --- |
| 0 | `active` | master gate, never write |
| 1 | `enabled` | the tint itself |
| 2 | `sunSchedulePermitted` | |
| 4 | `mode` | `0` = off, `1` = sunset to sunrise, `2` = custom |
| 8, 12 | schedule from | hour, minute |
| 16, 20 | schedule to | hour, minute |
| 24 | `disableFlags` | |
| 32 | `available` | |

## Brightness

`bin/brightness-helper.swift` uses the private `DisplayServices` framework.
This is deliberate: the public IODisplay API — what the Homebrew `brightness`
tool uses — fails on Apple Silicon built-in panels with error `-536870201`, and
`CoreDisplay_Display_GetUserBrightness` reports a stale `1.0`. Requires Swift
(`xcode-select --install`), which `nshift` already depends on.

Only the main display is adjusted. External displays are driven over DDC, which
`DisplayServices` does not control reliably; restoring a value that was never
read would be worse than leaving them alone.

## State

`cantsleep` records state in `${XDG_STATE_HOME:-~/.local/state}/cantsleep/state`,
holding the brightness and Night Shift state to restore. The file's presence is the authoritative
on/off state — not the clock setting, which you may change independently.

This is state rather than runtime data (unlike `nshift`'s timer PID in
`TMPDIR`) because the saved brightness must survive a reboot to be restorable.
If the file is lost, `cantsleep off` reports that it has no level to restore
and leaves brightness alone.

## Environment

| Variable | Default | Meaning |
| --- | --- | --- |
| `CANTSLEEP_BRIGHTNESS` | `30` | Dim target, percent |
| `CANTSLEEP_FOCUS_ON` | `Wind Down On` | Shortcut run on entry |
| `CANTSLEEP_FOCUS_OFF` | `Wind Down Off` | Shortcut run on exit |
