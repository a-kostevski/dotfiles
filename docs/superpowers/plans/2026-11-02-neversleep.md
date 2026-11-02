# neversleep Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `bin/neversleep`, a persistent never-sleep toggle using `pmset`. Make the macOS hardening script allow sleep by default.

**Architecture:** A POSIX `sh` script reads the live per-source `sleep` values from `pmset -g custom`, with no state file. It switches between `sudo pmset -a sleep 0` and `sudo pmset -a sleep 30`. `config/macos/harden.zsh` now sets sleep to 30 with hibernatemode 3. Its audit treats `sleep 0` as a deliberate never-sleep state, not as drift.

**Tech Stack:** POSIX sh, zsh, macOS `pmset`, shellcheck.

**Spec:** `docs/superpowers/specs/2026-11-02-neversleep-design.md`

## Global Constraints

- macOS only. The only power-management interface is `pmset`.
- The off timer is 30 minutes (`OFF_SLEEP_MINUTES=30` in `bin/neversleep`, `SLEEP_TIME=30` in harden.zsh). Each file has a comment pointing to the other.
- `HIBERNATE_MODE=3` in harden.zsh.
- Only system sleep changes. Display sleep and screen lock are never touched.
- No notifications. `sudo` needs a terminal.
- Tests never change real power settings. Stub `pmset` and `sudo` on `PATH`, or call functions with fixture text.
- The repo has no `tests/` directory, and the user removed it on purpose. Test scripts live in the session scratchpad and are **not committed**.
- Verification gates: `make .lint-shell` (shellcheck `-S warning`, the tree must stay warning-clean), `sh -n`, `zsh -n`.
- Match each file's indentation. `bin/nosleep` and `config/macos/harden.zsh` both use 3 spaces.

Scratchpad (referred to as `$SP` below):
`/private/tmp/claude-501/-Users-antonkostevski-dev-repos-github-com-a-kostevski-dotfiles/96fd97c4-49ac-4d9f-8bde-64b7ed7f56e5/scratchpad`

---

### Task 1: `bin/neversleep`

**Files:**
- Create: `bin/neversleep` (mode 755)
- Test (not committed): `$SP/neversleep-test.sh`

**Interfaces:**
- Consumes: nothing.
- Produces: CLI `neversleep [on|off|toggle|status] [-q|--quiet] [-s|--status] [-h|--help]`.
  - The status line format is `Never-sleep: On (Battery 0, AC 0)` or `Never-sleep: Off (...)`.
  - Exit 0 on success, 1 on any error.

- [ ] **Step 1: Write the failing test**

Create `$SP/neversleep-test.sh`:

```sh
#!/bin/sh
# Stubbed tests for bin/neversleep. Never touches real power settings.
set -u

REPO=/Users/antonkostevski/dev/repos/github.com/a-kostevski/dotfiles
T=$(mktemp -d "${TMPDIR:-/tmp}/neversleep-test.XXXXXX")
mkdir -p "$T/bin"
fails=0

# pmset stub: `-g custom` prints $T/custom (exit 1 if $T/pmset_fail exists);
# `-a sleep N` logs the call and rewrites every sleep line to N.
cat >"$T/bin/pmset" <<EOF
#!/bin/sh
if [ "\$1" = "-g" ] && [ "\$2" = "custom" ]; then
   [ -f "$T/pmset_fail" ] && exit 1
   cat "$T/custom"
elif [ "\$1" = "-a" ] && [ "\$2" = "sleep" ]; then
   echo "pmset -a sleep \$3" >>"$T/calls"
   sed "s/^ sleep  *[0-9][0-9]*\$/ sleep \$3/" "$T/custom" >"$T/custom.new"
   mv "$T/custom.new" "$T/custom"
else
   exit 2
fi
EOF
# sudo stub: fails if $T/sudo_fail exists, otherwise runs the command.
cat >"$T/bin/sudo" <<EOF
#!/bin/sh
[ -f "$T/sudo_fail" ] && exit 1
exec "\$@"
EOF
chmod +x "$T/bin/pmset" "$T/bin/sudo"

# custom <battery-sleep> <ac-sleep>
custom() {
   printf 'Battery Power:\n Sleep On Power Button 1\n sleep %s\n displaysleep 20\nAC Power:\n Sleep On Power Button 1\n sleep %s\n displaysleep 20\n' "$1" "$2" >"$T/custom"
   rm -f "$T/calls" "$T/pmset_fail" "$T/sudo_fail"
}

run() { PATH="$T/bin:$PATH" "$REPO/bin/neversleep" "$@"; }

check() { # check <name> <expected> <actual>
   if [ "$2" = "$3" ]; then
      echo "ok   $1"
   else
      echo "FAIL $1: expected [$2] got [$3]"
      fails=$((fails + 1))
   fi
}

custom 0 0;   check "status all-0"  "Never-sleep: On (Battery 0, AC 0)"   "$(run status)"
custom 30 30; check "status all-30" "Never-sleep: Off (Battery 30, AC 30)" "$(run status)"
custom 30 0;  check "status mixed"  "Never-sleep: Off (Battery 30, AC 0)"  "$(run status)"
custom 30 30; check "-s flag"       "Never-sleep: Off (Battery 30, AC 30)" "$(run -s)"

custom 30 30; run toggle >/dev/null; check "toggle from off" "pmset -a sleep 0"  "$(cat "$T/calls")"
check "toggle from off -> status" "Never-sleep: On (Battery 0, AC 0)" "$(run status)"
custom 0 0;   run >/dev/null;        check "no-arg toggles from on" "pmset -a sleep 30" "$(cat "$T/calls")"
custom 30 0;  run toggle >/dev/null; check "toggle from mixed" "pmset -a sleep 0"  "$(cat "$T/calls")"
custom 30 30; run on >/dev/null;     check "on"  "pmset -a sleep 0"  "$(cat "$T/calls")"
custom 0 0;   run off >/dev/null;    check "off" "pmset -a sleep 30" "$(cat "$T/calls")"

custom 30 30; check "quiet on prints nothing" "" "$(run on -q)"
custom 30 30; check "quiet status still prints" "Never-sleep: Off (Battery 30, AC 30)" "$(run status --quiet)"

custom 30 30; touch "$T/pmset_fail"; run status >/dev/null 2>&1; check "unreadable pmset exits 1" 1 "$?"
custom 30 30; touch "$T/sudo_fail";  run on >/dev/null 2>&1;     check "sudo failure exits 1" 1 "$?"
custom 30 30; run bogus >/dev/null 2>&1; check "unknown arg exits 1" 1 "$?"
custom 30 30; run --help >/dev/null 2>&1; check "--help exits 0" 0 "$?"

rm -rf "$T"
[ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
```

- [ ] **Step 2: Run the test and confirm it fails**

Run: `sh $SP/neversleep-test.sh`
Expected: `15 FAILED`, because `bin/neversleep` does not exist yet. `quiet on prints nothing` passes anyway: a missing script also prints nothing to stdout.

- [ ] **Step 3: Write the implementation**

Create `bin/neversleep`:

```sh
#!/bin/sh

#######################################
# Script Name: neversleep
# Description: Toggle persistent never-sleep on macOS. While on, the system
#              never idle-sleeps on any power source; the display still
#              sleeps and locks as usual (to keep the display awake, use
#              nosleep).
# Usage: neversleep [--help|--status|--quiet|on|off|toggle]
#######################################

set -eu

# Must match SLEEP_TIME in config/macos/harden.zsh, the hardened default.
OFF_SLEEP_MINUTES=30

quiet=false
cmd=""

die() {
   echo "neversleep: $1" >&2
   exit 1
}

say() {
   [ "$quiet" = true ] || echo "  $1"
}

# One "<source> <minutes>" line per power source, e.g. "Battery 0".
sleep_values() {
   pmset -g custom | awk '
      /^Battery Power:/ { src = "Battery"; next }
      /^AC Power:/ { src = "AC"; next }
      /^UPS Power:/ { src = "UPS"; next }
      src != "" && $1 == "sleep" && $2 ~ /^[0-9]+$/ { print src, $2 }
   '
}

# On only when every power source reports sleep 0.
never_sleep_on() {
   echo "$1" | awk '$2 != 0 { off = 1 } END { exit off }'
}

# "Battery 0, AC 0"
format_values() {
   echo "$1" | awk '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, $2 }'
}

set_sleep() {
   sudo pmset -a sleep "$1" || die "pmset failed (sudo refused?)"
}

turn_on() {
   set_sleep 0
   say "Never-sleep on: the system will not idle-sleep"
}

turn_off() {
   set_sleep "$OFF_SLEEP_MINUTES"
   say "Never-sleep off: the system sleeps after ${OFF_SLEEP_MINUTES} min idle"
}

for arg in "$@"; do
   case "$arg" in
      -h | --help)
         cat <<EOF
neversleep - toggle persistent never-sleep on macOS

USAGE:
    neversleep [OPTIONS] [on|off|toggle|status]

OPTIONS:
    -h, --help      Show this help message
    -s, --status    Show whether never-sleep is on
    -q, --quiet     Change state without terminal output

DESCRIPTION:
    on sets "pmset -a sleep 0" so the system never idle-sleeps, on battery
    and AC alike; off restores a ${OFF_SLEEP_MINUTES}-minute sleep timer. The setting
    survives reboot. Display sleep and the screen lock are not touched.
    With no argument the state toggles. Changing it needs sudo.

    For a temporary, display-awake inhibitor, use nosleep.
EOF
         exit 0
         ;;
      -q | --quiet) quiet=true ;;
      -s | --status) cmd="status" ;;
      on | off | toggle | status) cmd="$arg" ;;
      *)
         die "unknown option: $arg. Use --help for usage information."
         ;;
   esac
done

[ -n "$cmd" ] || cmd="toggle"

[ "$(uname -s)" = Darwin ] || die "macOS only"
command -v pmset >/dev/null 2>&1 || die "pmset not found"

values=$(sleep_values)
[ -n "$values" ] || die "could not read sleep settings from pmset -g custom"

case "$cmd" in
   status)
      if never_sleep_on "$values"; then
         state=On
      else
         state=Off
      fi
      echo "Never-sleep: $state ($(format_values "$values"))"
      ;;
   on) turn_on ;;
   off) turn_off ;;
   toggle)
      if never_sleep_on "$values"; then
         turn_off
      else
         turn_on
      fi
      ;;
esac
```

Then: `chmod 755 bin/neversleep`

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `sh $SP/neversleep-test.sh`
Expected: 16 `ok` lines, then `ALL PASS`.

Run: `sh -n bin/neversleep && make .lint-shell`
Expected: no output from `sh -n`, and `lint-shell: checking N script(s)` with exit 0. N is one more than before.

Run the real read-only status, which needs no sudo and changes nothing: `bin/neversleep status`
Expected: one line such as `Never-sleep: On (Battery 0, AC 0)`.

- [ ] **Step 5: Link it and commit**

Run: `bin/dotfiles sync`. `bin` is a `tree` entry in `manifest.conf` that links each file into `~/.local/bin`.
Check: `readlink ~/.local/bin/neversleep` should print the repo's `bin/neversleep` path.

```bash
git add bin/neversleep
git commit -m "feat(bin): add neversleep persistent never-sleep toggle"
```

---

### Task 2: Hardening allows sleep by default

**Files:**
- Modify: `config/macos/harden.zsh`, the constants block (currently lines 20-26), the `configure_power` comment, and `audit_power`
- Test (not committed): `$SP/harden-power-test.zsh`

**Interfaces:**
- Consumes: the `bin/neversleep` name, used in comments and the audit note (Task 1).
- Produces: `audit_pmset_output <pmset -g text>`, a new function split out of `audit_power`. It updates `AUDIT_DRIFT_COUNT` and logs through `log_security`.

- [ ] **Step 1: Write the failing test**

Create `$SP/harden-power-test.zsh`:

```zsh
#!/usr/bin/env zsh
# Sources harden.zsh (main is guarded) and checks audit_pmset_output
# against fixture `pmset -g` text. Never touches real power settings.
REPO=/Users/antonkostevski/dev/repos/github.com/a-kostevski/dotfiles
export XDG_STATE_HOME=$(mktemp -d)
source "$REPO/config/macos/harden.zsh"
set +e
log_security() { print -r -- "LOG: $1"; }
fails=0

fixture() { # fixture <sleep>
   printf ' sleep                %s\n displaysleep         20\n hibernatemode        3\n DestroyFVKeyOnStandby 1\n womp                 0\n' "$1"
}

check() { # check <name> <expected> <actual>
   if [[ "$2" == "$3" ]]; then print "ok   $1"; else print "FAIL $1: expected [$2] got [$3]"; fails=$((fails + 1)); fi
}

check "SLEEP_TIME" 30 "$SLEEP_TIME"
check "HIBERNATE_MODE" 3 "$HIBERNATE_MODE"

for case_ in "0 0 note" "30 0 ok" "10 1 drift"; do
   set -- ${=case_}
   AUDIT_DRIFT_COUNT=0
   out=$(audit_pmset_output "$(fixture "$1")"; print "DRIFT=$AUDIT_DRIFT_COUNT")
   check "sleep $1 drift count" "DRIFT=$2" "${out##*$'\n'}"
   case "$3" in
      note)  [[ "$out" == *"AUDIT note:  pmset sleep 0"* ]]; check "sleep 0 logs note" 0 "$?" ;;
      ok)    [[ "$out" == *"AUDIT ok:    pmset sleep"* ]]; check "sleep 30 ok" 0 "$?" ;;
      drift) [[ "$out" == *"AUDIT drift: pmset sleep"* ]]; check "sleep 10 drift" 0 "$?" ;;
   esac
done

rm -rf "$XDG_STATE_HOME"
(( fails == 0 )) && print "ALL PASS" || { print "$fails FAILED"; exit 1; }
```

- [ ] **Step 2: Run the test and confirm it fails**

Run: `zsh $SP/harden-power-test.zsh`
Expected: `FAIL SLEEP_TIME: expected [30] got [0]` and `FAIL HIBERNATE_MODE: expected [3] got [0]`. stderr shows `command not found: audit_pmset_output`. The note, ok and drift string checks and the sleep-10 drift count also fail. Ends with `6 FAILED`. The sleep-0 and sleep-30 drift counts pass anyway, because a missing function leaves the count at 0.

- [ ] **Step 3: Implement the change**

3a. Replace the constants block:

```zsh
# This machine deliberately never system-sleeps (it hosts local services),
# on battery as well as AC (pmset -a). hibernatemode 0 writes no hibernation
# image, so destroyfvkeyonstandby has nothing to protect here; the real
# compensations are the immediate screen lock and the screen-saver idle timer.
readonly SLEEP_TIME=0
readonly DISPLAY_SLEEP_TIME=20
readonly HIBERNATE_MODE=0
```

with:

```zsh
# System sleep is allowed by default; bin/neversleep toggles never-sleep
# (sleep 0) while the machine hosts services, and its off value must match
# SLEEP_TIME. hibernatemode 3 (the laptop default) writes a hibernation
# image, so a dead battery does not lose the session and
# destroyfvkeyonstandby has an image to protect.
readonly SLEEP_TIME=30
readonly DISPLAY_SLEEP_TIME=20
readonly HIBERNATE_MODE=3
```

3b. In the comment above `configure_power`, replace:

```zsh
# standby, and no wake-on-LAN. See the SLEEP_TIME note for the always-on
# trade-off.
```

with:

```zsh
# standby, and no wake-on-LAN. See the SLEEP_TIME note.
```

3c. Replace the whole `audit_power` function:

```zsh
audit_power() {
   local pmset_output key expected actual
   pmset_output=$(/usr/bin/pmset -g 2>/dev/null) || {
      log_security "AUDIT skip:  could not read pmset settings"
      return 0
   }
   local -A pmset_expected=(
      sleep "$SLEEP_TIME"
      displaysleep "$DISPLAY_SLEEP_TIME"
      hibernatemode "$HIBERNATE_MODE"
      destroyfvkeyonstandby 1
      womp 0
   )
   for key in "${(k)pmset_expected[@]}"; do
      expected="${pmset_expected[$key]}"
      # Same parse as restore_pmset: keys may print capitalized and lines may
      # carry annotations, so require a numeric second column.
      actual=$(print -r -- "$pmset_output" | awk -v k="$key" 'tolower($1) == k && $2 ~ /^[0-9]+$/ {print $2; exit}')
      audit_check "pmset $key" "$expected" "${actual:-(unset)}"
   done
}
```

with:

```zsh
audit_power() {
   local pmset_output
   pmset_output=$(/usr/bin/pmset -g 2>/dev/null) || {
      log_security "AUDIT skip:  could not read pmset settings"
      return 0
   }
   audit_pmset_output "$pmset_output"
}

# Split from audit_power so the comparison can be checked against fixture
# `pmset -g` text.
audit_pmset_output() {
   local pmset_output="$1" key expected actual
   local -A pmset_expected=(
      sleep "$SLEEP_TIME"
      displaysleep "$DISPLAY_SLEEP_TIME"
      hibernatemode "$HIBERNATE_MODE"
      destroyfvkeyonstandby 1
      womp 0
   )
   for key in "${(k)pmset_expected[@]}"; do
      expected="${pmset_expected[$key]}"
      # Same parse as restore_pmset: keys may print capitalized and lines may
      # carry annotations, so require a numeric second column.
      actual=$(print -r -- "$pmset_output" | awk -v k="$key" 'tolower($1) == k && $2 ~ /^[0-9]+$/ {print $2; exit}')
      # sleep 0 is the never-sleep state bin/neversleep sets on purpose.
      if [[ "$key" == sleep && "$actual" == 0 ]]; then
         log_security "AUDIT note:  pmset sleep 0 — never-sleep on (bin/neversleep); not counted as drift"
         continue
      fi
      audit_check "pmset $key" "$expected" "${actual:-(unset)}"
   done
}
```

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `zsh $SP/harden-power-test.zsh`
Expected: every line `ok`, ending with `ALL PASS`.

Run: `zsh -n config/macos/harden.zsh && make .lint-shell`
Expected: no output from `zsh -n`. Lint exits 0.

Run: `grep -n 'always-on\|never system-sleeps' config/macos/harden.zsh`
Expected: no matches.

- [ ] **Step 5: Commit**

```bash
git add config/macos/harden.zsh
git commit -m "feat(macos): allow system sleep by default; neversleep toggles it"
```

---

## Not in this plan (applying it is the user's call)

- `harden.zsh` is not re-run. The live machine keeps `sleep 0` and `hibernatemode 0` until the user runs it, or until `neversleep off` sets sleep to 30. hibernatemode stays 0 until hardening is re-run.
