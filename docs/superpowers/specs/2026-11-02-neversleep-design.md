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
| Scope | System sleep only; display sleep and lock untouched |
| Hardening default | Sleep allowed (30 min), not never-sleep |

## Command: `bin/neversleep`

```
neversleep [on|off|toggle|status] [-q|--quiet] [-h|--help]
```

- No command → `toggle`.
- `on` → `sudo pmset -a sleep 0`
- `off` → `sudo pmset -a sleep 30`
- `status` → e.g. `Never-sleep: On (Battery 0, AC 0)`; read-only, no sudo.
- `-q` suppresses on/off/toggle output; `status` always prints; errors
  always go to stderr.
- POSIX `sh`, `set -eu`, same layout as `bin/nosleep`.

### State

- Read live from `pmset -g custom` each run; no state file.
- On = every power source section (`Battery Power:`, `AC Power:`,
  `UPS Power:`) reports `sleep 0`.
- Any other mix (e.g. AC 0, Battery 30) = Off; `toggle` then turns it on.

### Errors

- Not macOS, or `pmset` missing → error, exit 1.
- `pmset -g custom` unreadable or no `sleep` value → error, exit 1.
- `sudo pmset` fails (e.g. password refused) → error, exit 1.
- No notifications: `sudo` needs a terminal for the password, so hotkey
  use is not a goal.

## Hardening changes: `config/macos/harden.zsh`

- `SLEEP_TIME=30` (was 0).
- `HIBERNATE_MODE=3` (was 0): laptop default; keeps the session if the
  battery dies while asleep, and gives `destroyfvkeyonstandby` an image to
  act on.
- `audit_power`: `sleep 0` logs `AUDIT note: never-sleep on (neversleep)`
  and does not count as drift. Any other non-30 value is drift.
- Comments: drop the always-on rationale; point to `neversleep`.
- `neversleep`'s off value (30) duplicates `SLEEP_TIME`; each file notes
  the other.

## Testing

- `make .lint-shell`, `sh -n bin/neversleep`, `zsh -n config/macos/harden.zsh`.
- Stub `pmset` and `sudo` on `PATH` (no real power changes):
  - on / off / toggle from each state
  - status for all-0, all-30, mixed
  - unreadable `pmset` output and failing `sudo` → exit 1
- Sourced `harden.zsh` with stubbed `pmset -g`: `audit_power` with sleep 0
  (note, no drift), 30 (ok), 10 (drift).

## Out of scope

- Display sleep / screen lock (that is `nosleep`).
- Per-source timers.
- Launcher/hotkey integration.
