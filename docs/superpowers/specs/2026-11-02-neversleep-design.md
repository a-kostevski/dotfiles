# neversleep — persistent never-sleep toggle

Date: 2026-11-02

## Goal

Toggle "never system-sleep" on macOS with one command, instead of the
hardening script forcing it permanently.

## Decisions

| Topic | Decision |
|---|---|
| Mechanism | `pmset` (persistent across reboot), not `caffeinate` |
| Off timer | 30 min, battery and AC alike |
| Scope | System sleep and screen saver; display sleep timer and lock delay untouched |
| Hardening default | Sleep allowed (30 min), not never-sleep |
| disablesleep | Toggled with the timer: `on` sets `disablesleep 1` (lid-closed too), `off` sets `disablesleep 0` |
| Screen saver | Toggled with the timer: `on` sets `idleTime 0` so idling does not lock, `off` sets `idleTime 300` |
| Re-harden | Re-running hardening while never-sleep is on keeps it on |

## Command: `bin/neversleep`

```
neversleep [on|off|toggle|status] [-q|--quiet] [-h|--help]
```

- No command → `toggle`.
- `on` → `sudo pmset -a sleep 0 disablesleep 1` (one call, so the two
  settings can't end up out of step), then `defaults -currentHost write
  com.apple.screensaver idleTime -int 0` (no sudo). Message: `Never-sleep
  on: no system sleep, even with the lid closed, and no screen saver`.
- `off` → `sudo pmset -a sleep 30 disablesleep 0`, then `idleTime -int
  300`. Message: `Never-sleep off: the system sleeps after 30 min idle,
  screen saver after 300 s`.
- After `pmset`, the sleep state is read back and must match before the
  screen saver is changed; `pmset` can exit 0 without applying
  `disablesleep`.
- `status` → e.g. `Never-sleep: On (Battery 0, AC 0, SleepDisabled 1, screen
  saver idle 0)`; read-only, no sudo.
- `-q` suppresses on/off/toggle output; `status` always prints; errors
  always go to stderr.
- POSIX `sh`, `set -eu`, same layout as `bin/nosleep`.

### State

- Read live each run; no state file: `pmset -g custom` for `sleep`,
  plain `pmset -g` for `SleepDisabled` (system-wide, so `custom` does not
  list it), `defaults -currentHost read` for `idleTime`.
- On = every power source section (`Battery Power:`, `AC Power:`,
  `UPS Power:`) reports `sleep 0` AND `SleepDisabled 1` AND `idleTime` is 0.
  An absent `SleepDisabled` line counts as 0; an absent `idleTime` is not 0.
- Anything else (e.g. AC 0 / Battery 30, or sleep 0 with SleepDisabled 0, or
  `idleTime` 300) = Off; `toggle` then turns it on.

### Errors

- Not macOS, or `pmset` missing → error, exit 1.
- `pmset -g custom` unreadable or no `sleep` value → error, exit 1.
- `sudo pmset` fails (e.g. password refused) → error, exit 1.
- `sudo pmset` exits 0 but the read-back state doesn't match → error,
  exit 1.
- No notifications: `sudo` needs a terminal for the password, so hotkey
  use is not a goal.

## Hardening changes: `config/macos/harden.zsh`

- `SLEEP_TIME=30` (was 0). `SCRIPT_VERSION` 1.5.0.
- `HIBERNATE_MODE=3` (was 0): laptop default; keeps the session if the
  battery dies while asleep, and gives `destroyfvkeyonstandby` an image to
  act on.
- `never_sleep_in <custom> <global>`: pure; true when every source has
  `sleep 0` (at least one sleep line required) and `SleepDisabled` is 1.
  `never_sleep_active` feeds it the live `pmset -g custom` / `pmset -g`
  (returns 1 if either read fails).
- `configure_power`: if never-sleep is active, log a NOTE and set only
  `displaysleep`; otherwise set `sleep 30 displaysleep 20` and
  `disablesleep 0`. Hibernatemode, destroyfvkeyonstandby and womp follow
  either way.
- `audit_pmset_output`: sleep 0 AND SleepDisabled 1 logs `AUDIT note:
  never-sleep on` and is not drift. Otherwise `sleep` is checked against 30
  and `SleepDisabled` against 0 (absent = 0), so a half-on state is drift.
- `configure_screen_lock`: if never-sleep is active (pmset state), log a NOTE
  and leave `idleTime` alone; the lock delay is still set.
- `audit_screen_lock`: `idleTime` 0 with never-sleep active logs a note and is
  not drift.
- Restore: `restore_sleep_disabled` re-applies `SleepDisabled` from the
  saved `pmset -g` (`pmset_backup.txt`); `pmset -g custom` does not record
  it. Absent in the backup → left unchanged.
- Comments: drop the always-on rationale; point to `neversleep`.
- `neversleep`'s `OFF_SLEEP_MINUTES` duplicates `SLEEP_TIME` and
  `OFF_SCREEN_SAVER_SECONDS` duplicates `SCREENSAVER_IDLE_SECONDS`; each file
  notes the other.

## Testing

- `make .lint-shell`, `sh -n bin/neversleep`, `zsh -n config/macos/harden.zsh`.
- Stub `pmset` (`-g custom`, `-g`, `-a sleep`, `-a disablesleep`) and `sudo`
  on `PATH` (no real power changes):
  - status for 0/0+SD 1 (On), 0/0+SD 0, 30/30+SD 1, SD absent (all Off)
  - on / off / toggle from each state, including half-on; exact call order
  - `-q`, unreadable `pmset`, failing `sudo`, unknown arg, `--help`
- Sourced `harden.zsh` with stubbed `log_security` / `execute_command`:
  - `never_sleep_in`: on, one source 30, SD 0, SD absent, no sleep lines
  - `audit_pmset_output`: (0, SD 1) note; (30, SD 0) ok; (30, SD 1) and
    (0, SD 0) and (10, SD absent) drift
  - `configure_power` with `never_sleep_active` true / false
  - `restore_sleep_disabled` with and without a `SleepDisabled` line

## Out of scope

- Display sleep timer / lock delay (keeping the display awake is `nosleep`).
- Per-source timers.
- Launcher/hotkey integration.
