#!/usr/bin/env zsh

# macOS security hardening is intentionally a separate, explicitly requested
# operation. Every required command must succeed: a partial hardening run is
# reported as a failure, never as a successful completion.
#
# Usage:
#   harden.zsh                        Apply hardening (prompts for confirmation)
#   harden.zsh --audit                Report drift from the hardened state (read-only)
#   harden.zsh --restore <backup-dir> Revert a previous run from its backup
set -euo pipefail

readonly SCRIPT_VERSION="1.6.0"
readonly SCRIPT_DATE="2026-12-15"
readonly MIN_MACOS_VERSION="10.15"
readonly LOGIN_MESSAGE="Hej motherfucker"
readonly LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
readonly LOG_FILE="$LOG_DIR/macos_hardening.log"
readonly BACKUP_ROOT="$LOG_DIR/macos-hardening"
# System sleep is allowed by default; bin/neversleep toggles never-sleep
# (sleep 0, disablesleep 1, screen saver off) while the machine hosts services;
# its OFF_SLEEP_MINUTES must equal SLEEP_TIME and its OFF_SCREEN_SAVER_SECONDS
# must equal SCREENSAVER_IDLE_SECONDS. hibernatemode 3 (the laptop default) writes a hibernation
# image, so a dead battery does not lose the session and
# destroyfvkeyonstandby has an image to protect.
readonly SLEEP_TIME=30
readonly DISPLAY_SLEEP_TIME=20
readonly HIBERNATE_MODE=3
readonly SCREENSAVER_IDLE_SECONDS=300

# Preference domains the hardening steps write to, backed up individually so
# --restore can defaults-import them faithfully (the whole-defaults dump kept
# in defaults_backup.plist is a human-readable record, not importable).
readonly -a SYSTEM_PREF_DOMAINS=(
   /Library/Preferences/com.apple.SoftwareUpdate
   /Library/Preferences/com.apple.commerce
   /Library/Preferences/com.apple.loginwindow
   /Library/Preferences/com.apple.locationmenu
)
readonly -a USER_PREF_DOMAINS=(
   com.apple.AdLib
   com.apple.LaunchServices
)
readonly -a HARDENED_PMSET_KEYS=(sleep displaysleep hibernatemode destroyfvkeyonstandby womp)
# Inbound-listening launchd services this script disables. Remote Login
# (system/com.openssh.sshd) is deliberately excluded — see configure_services.
readonly -a HARDENED_SERVICES=(
   system/com.apple.ODSAgent
   system/com.apple.screensharing
   system/com.apple.smbd
   system/com.apple.nfsd
   system/com.apple.AEServer
)

typeset -g LAST_BACKUP_DIR=""
typeset -g HARDENING_USERNAME=""
typeset -g AUDIT_DRIFT_COUNT=0

initialize_logging() {
   # Hardening logs and backups may describe the machine's security posture.
   # Keep them in user-owned storage and make them private before writing.
   umask 077
   mkdir -p "$LOG_DIR" || return 1
   chmod 700 "$LOG_DIR" || return 1
   touch "$LOG_FILE" || return 1
   chmod 600 "$LOG_FILE" || return 1
}

log_security() {
   local timestamp
   timestamp=$(date '+%Y-%m-%d %H:%M:%S')
   print -r -- "[$timestamp] $1" | tee -a "$LOG_FILE"
   # syslog is useful when it is available, but it is not a hardening action
   # and must not hide the result of the command being logged.
   command -v logger >/dev/null 2>&1 && logger -p security.info "macOS hardening: $1" || true
}

check_compatibility() {
   # Lexicographic comparison misorders versions ("9.x" > "10.15");
   # is-at-least compares numerically per component.
   autoload -Uz is-at-least
   if ! is-at-least "$MIN_MACOS_VERSION" "$(sw_vers -productVersion)"; then
      log_security "ERROR: Unsupported macOS version. Minimum required: $MIN_MACOS_VERSION"
      return 1
   fi
}

# Export one preference domain, or record its absence with a .missing marker
# so restore deletes the domain rather than importing an empty plist. A failed
# export (e.g. sudo denied) is an error, never absence: restore would
# otherwise delete a domain that existed.
backup_domain() {
   local use_sudo="$1" domain="$2" dest="$3"
   local -a runner=()
   if [[ "$use_sudo" == sudo ]]; then
      runner=(/usr/bin/sudo)
   fi
   if ! "${runner[@]}" /usr/bin/defaults export "$domain" - >"$dest" 2>/dev/null; then
      rm -f "$dest"
      log_security "ERROR: Failed to back up preference domain $domain"
      return 1
   fi
   # defaults export succeeds for a nonexistent domain, emitting an empty
   # dict, so absence must be detected from the exported content.
   if ! grep -q "<key>" "$dest"; then
      rm -f "$dest"
      : >"${dest}.missing"
   fi
}

# socketfilterfw on current macOS (verified on 26) no longer accepts the
# logging flags; the firewall logs to the unified log unconditionally.
firewall_supports_logging() {
   local usage
   usage=$(/usr/libexec/ApplicationFirewall/socketfilterfw -h 2>&1) || true
   [[ "$usage" == *--setloggingmode* ]]
}

# Back up the mutable state before changing it. The backup directory is owned
# by the invoking user, never /var/root, so it can be created before sudo work.
backup_settings() {
   local backup_dir

   umask 077
   mkdir -p "$BACKUP_ROOT" || {
      log_security "ERROR: Could not create backup root: $BACKUP_ROOT"
      return 1
   }
   chmod 700 "$BACKUP_ROOT" || {
      log_security "ERROR: Could not secure backup root: $BACKUP_ROOT"
      return 1
   }
   backup_dir=$(mktemp -d "$BACKUP_ROOT/security_backup_XXXXXXXX") || {
      log_security "ERROR: Could not create backup directory under: $BACKUP_ROOT"
      return 1
   }
   chmod 700 "$backup_dir" || return 1
   LAST_BACKUP_DIR="$backup_dir"
   log_security "Creating backup at $backup_dir"

   if ! defaults read >"$backup_dir/defaults_backup.plist"; then
      log_security "ERROR: Failed to back up user defaults"
      return 1
   fi
   # pmset -g shows only the active power source; -g custom lists every
   # source separately and is what restore uses.
   if ! pmset -g >"$backup_dir/pmset_backup.txt" \
      || ! pmset -g custom >"$backup_dir/pmset_custom_backup.txt"; then
      log_security "ERROR: Failed to back up power-management settings"
      return 1
   fi

   local domain
   for domain in "${SYSTEM_PREF_DOMAINS[@]}"; do
      backup_domain sudo "$domain" "$backup_dir/${domain:t}.plist" || return 1
   done
   for domain in "${USER_PREF_DOMAINS[@]}"; do
      backup_domain nosudo "$domain" "$backup_dir/${domain:t}.plist" || return 1
   done

   if ! {
      /usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate
      /usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --getstealthmode
      if firewall_supports_logging; then
         /usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --getloggingmode
      fi
      /usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --getallowsigned
   } >"$backup_dir/firewall_backup.txt" 2>&1; then
      log_security "ERROR: Failed to back up firewall state"
      return 1
   fi
   # The screen-saver idle timer is a per-host key, which the per-user domain
   # exports above do not cover.
   if ! /usr/bin/defaults -currentHost read com.apple.screensaver idleTime \
      >"$backup_dir/screensaver_idletime.txt" 2>/dev/null; then
      rm -f "$backup_dir/screensaver_idletime.txt"
      : >"$backup_dir/screensaver_idletime.txt.missing"
   fi
   if ! /usr/bin/sudo /bin/launchctl print-disabled system >"$backup_dir/launchctl_disabled.txt"; then
      log_security "ERROR: Failed to back up service state"
      return 1
   fi
}

# Request user confirmation. Return 2 for an intentional abort, and 1 when
# confirmation could not be read so callers never mistake EOF for approval.
confirm_changes() {
   local response
   echo "This script will modify system security settings."
   echo "Version: $SCRIPT_VERSION (Updated: $SCRIPT_DATE)"
   if ! read -r "response?Do you want to continue? (y/N) "; then
      log_security "ERROR: Could not read hardening confirmation"
      return 1
   fi
   [[ "$response" =~ ^[Yy]$ ]] || return 2
}

execute_command() {
   local cmd="$1"
   local desc="$2"
   log_security "Executing: $desc"
   if ! eval "$cmd"; then
      log_security "ERROR: Command failed: $desc"
      return 1
   fi
}

# Configure automatic updates
configure_updates() {
   local update_commands=(
      "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticCheckEnabled -bool true"
      "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool true"
      "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates -bool true"
      "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.commerce AutoUpdate -bool true"
      "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall -bool true"
      "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall -bool true"
   )
   local cmd

   for cmd in "${update_commands[@]}"; do
      execute_command "$cmd" "Configuring automatic updates" || return 1
   done
}

# Firewall
configure_firewall() {
   # The com.apple.alf plist is no longer honored on macOS 15+; socketfilterfw
   # is the supported interface for the application firewall's main switch.
   execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on" "Enabling firewall" || return 1
   execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setstealthmode on" "Enabling stealth mode" || return 1
   if firewall_supports_logging; then
      execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setloggingmode on" "Enabling firewall logging" || return 1
      execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setloggingopt detail" "Setting detailed logging" || return 1
   else
      log_security "Firewall logging flags not supported on this macOS; skipping"
   fi
   # Signed software (built-in and downloaded) must not punch inbound holes
   # automatically; every allowance should be an explicit user decision.
   execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setallowsigned off" "Disabling auto-allow for built-in signed software" || return 1
   execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setallowsignedapp off" "Disabling auto-allow for downloaded signed software" || return 1
}

# System services. Remote Login (system/com.openssh.sshd) is deliberately not
# touched here: disabling it from a hardening run could lock out an active ssh
# session; turn it off manually in System Settings if unused.
configure_services() {
   local service

   for service in "${HARDENED_SERVICES[@]}"; do
      execute_command "/usr/bin/sudo /bin/launchctl disable $service" "Disabling service: $service" || return 1
   done
}

# Login window: banner and no guest account
configure_loginwindow() {
   execute_command "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.loginwindow LoginwindowText -string \"$LOGIN_MESSAGE\"" "Setting login window banner" || return 1
   execute_command "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.loginwindow GuestEnabled -bool false" "Disabling guest account" || return 1
}

# True (0) when `pmset -g custom` text and `pmset -g` text together show
# never-sleep: every power source has sleep 0 (at least one sleep line) and
# SleepDisabled is 1 (an absent line counts as 0). Pure, for fixture tests.
never_sleep_in() {
   local custom="$1" global="$2" sleeps disabled
   sleeps=$(print -r -- "$custom" | awk '
      /^(Battery|AC|UPS) Power:/ { src = 1; next }
      src && $1 == "sleep" && $2 ~ /^[0-9]+$/ { n++; if ($2 != 0) bad = 1 }
      END { print (n > 0 && !bad) ? "yes" : "no" }
   ')
   disabled=$(print -r -- "$global" | awk '$1 == "SleepDisabled" && $2 ~ /^[0-9]+$/ {print $2; exit}')
   [[ "$sleeps" == yes && "${disabled:-0}" == 1 ]]
}

# Reads the live settings; returns 1 if either read fails.
never_sleep_active() {
   local custom global
   custom=$(/usr/bin/pmset -g custom 2>/dev/null) || return 1
   global=$(/usr/bin/pmset -g 2>/dev/null) || return 1
   never_sleep_in "$custom" "$global"
}

# pmset can exit 0 without applying disablesleep (it does when run without
# root), so confirm SleepDisabled from a fresh `pmset -g`. An absent line
# counts as 0.
verify_sleep_disabled() {
   local expected="$1" global actual
   global=$(/usr/bin/pmset -g 2>/dev/null) || {
      log_security "ERROR: Could not read pmset to confirm SleepDisabled $expected"
      return 1
   }
   actual=$(print -r -- "$global" | awk 'tolower($1) == "sleepdisabled" && $2 ~ /^[0-9]+$/ {print $2; exit}')
   if [[ "${actual:-0}" != "$expected" ]]; then
      log_security "ERROR: pmset exited 0 but SleepDisabled is ${actual:-0}, not $expected"
      return 1
   fi
}

# Power management: sleep timers, hibernation mode, FileVault key eviction on
# standby, and no wake-on-LAN. See the SLEEP_TIME note. Re-running while
# never-sleep is on keeps it on: only the display timer is set.
configure_power() {
   if never_sleep_active; then
      log_security "NOTE: never-sleep is on (bin/neversleep); keeping sleep 0 and disablesleep 1"
      execute_command "/usr/bin/sudo /usr/bin/pmset -a displaysleep $DISPLAY_SLEEP_TIME" "Setting display sleep timer" || return 1
   else
      # One call, so sleep and disablesleep can't end up out of step.
      execute_command "/usr/bin/sudo /usr/bin/pmset -a sleep $SLEEP_TIME displaysleep $DISPLAY_SLEEP_TIME disablesleep 0" "Setting sleep timers and allowing system sleep (disablesleep 0)" || return 1
      verify_sleep_disabled 0 || return 1
   fi
   execute_command "/usr/bin/sudo /usr/bin/pmset -a hibernatemode $HIBERNATE_MODE" "Setting hibernation mode $HIBERNATE_MODE" || return 1
   execute_command "/usr/bin/sudo /usr/bin/pmset -a destroyfvkeyonstandby 1" "Evicting FileVault key on standby" || return 1
   execute_command "/usr/bin/sudo /usr/bin/pmset -a womp 0" "Disabling wake on network access" || return 1
}

# Require the password immediately when the screen locks. The old
# com.apple.screensaver askForPassword defaults are ignored on Ventura+;
# sysadminctl is the supported path and prompts for the user's password.
configure_screen_lock() {
   execute_command "/usr/sbin/sysadminctl -screenLock immediate -password -" "Requiring password immediately on screen lock" || return 1
   # The immediate lock only engages once the screen saver or display sleep
   # kicks in; without an idle timer the machine sits unlocked until
   # displaysleep. Per-host, matching where System Settings writes it.
   # Re-running while never-sleep is on keeps its screen saver setting.
   if never_sleep_active; then
      log_security "NOTE: never-sleep is on (bin/neversleep); keeping the screen saver idle timer"
      return 0
   fi
   execute_command "/usr/bin/defaults -currentHost write com.apple.screensaver idleTime -int $SCREENSAVER_IDLE_SECONDS" "Starting screen saver after $SCREENSAVER_IDLE_SECONDS seconds idle" || return 1
}

# Security settings. pwpolicy -setglobalpolicy is deprecated; configuration
# profiles are the supported path for password policy on current macOS, but
# the tool still applies these to local accounts.
configure_security() {
   # policyAttributeMinutesUntilFailedAuthenticationReset is not included:
   # setglobalpolicy accepts it but current macOS never records it (verified
   # via -getglobalpolicy on Tahoe), so writing it only feigns coverage.
   local password_policies=(
      "maxFailedLoginAttempts=5"
      "minChars=15"
      "requiresAlpha=1"
      "requiresNumeric=2"
      "requiresMixedCase=1"
      "usingHistory=15"
   )
   local policy

   for policy in "${password_policies[@]}"; do
      execute_command "/usr/bin/sudo /usr/bin/pwpolicy -n /Local/Default -setglobalpolicy \"$policy\"" "Setting password policy: $policy" || return 1
   done
}

# Privacy settings
configure_privacy() {
   # Write by domain, not plist path: direct file writes bypass cfprefsd's
   # cache and can be overwritten from it.
   execute_command "/usr/bin/defaults write com.apple.AdLib allowApplePersonalizedAdvertising -bool false" "Disabling ad tracking" || return 1
   execute_command "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.locationmenu.plist ShowSystemServices -bool true" "Configuring location services" || return 1
   # Guard against a stray LSQuarantine=0 override: without the quarantine
   # xattr on downloads, Gatekeeper never assesses them at all.
   execute_command "/usr/bin/defaults write com.apple.LaunchServices LSQuarantine -bool true" "Ensuring download quarantine is enabled" || return 1
}

# Read-only posture checks for controls this script must not toggle itself
# (FileVault enrollment is interactive; SIP and Gatekeeper are system-level
# switches). Reported so drift is visible; never fatal.
report_security_posture() {
   local filevault sip gatekeeper quarantine
   filevault=$(/usr/bin/fdesetup status 2>&1) || true
   sip=$(/usr/bin/csrutil status 2>&1) || true
   gatekeeper=$(/usr/sbin/spctl --status 2>&1) || true
   log_security "Posture: $filevault"
   log_security "Posture: $sip"
   log_security "Posture: $gatekeeper"
   [[ "$filevault" == *"On"* ]] || log_security "WARNING: FileVault is not enabled (System Settings > Privacy & Security, or fdesetup enable)"
   [[ "$sip" == *"enabled"* ]] || log_security "WARNING: System Integrity Protection is not enabled"
   [[ "$gatekeeper" == *"enabled"* ]] || log_security "WARNING: Gatekeeper assessments are not enabled"
   # An LSQuarantine=0 override stops downloads from being tagged with the
   # quarantine xattr, so Gatekeeper never assesses them even while enabled.
   quarantine=$(/usr/bin/defaults read com.apple.LaunchServices LSQuarantine 2>/dev/null) || quarantine=""
   [[ "$quarantine" != "0" ]] || log_security "WARNING: LSQuarantine is disabled — remove with: defaults delete com.apple.LaunchServices LSQuarantine"
}

# --audit support: compare every setting run_hardening writes against the
# live system and report drift without changing anything. Checks never abort
# the run under set -e; they only count mismatches.
audit_check() {
   local label="$1" expected="$2" actual="$3"
   if [[ "$actual" == "$expected" ]]; then
      log_security "AUDIT ok:    $label"
   else
      AUDIT_DRIFT_COUNT=$((AUDIT_DRIFT_COUNT + 1))
      log_security "AUDIT drift: $label — expected '$expected', found '$actual'"
   fi
}

audit_defaults() {
   local label="$1" expected="$2"
   shift 2
   local actual
   actual=$(/usr/bin/defaults read "$@" 2>/dev/null) || actual="(unset)"
   audit_check "$label" "$expected" "$actual"
}

audit_updates() {
   local key
   for key in AutomaticCheckEnabled AutomaticDownload AutomaticallyInstallMacOSUpdates ConfigDataInstall CriticalUpdateInstall; do
      audit_defaults "SoftwareUpdate $key" 1 /Library/Preferences/com.apple.SoftwareUpdate "$key"
   done
   audit_defaults "commerce AutoUpdate" 1 /Library/Preferences/com.apple.commerce AutoUpdate
}

audit_firewall() {
   local state stealth logging
   state=$(/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate 2>&1) || state="(unreadable)"
   [[ "$state" == *"enabled"* ]] && state=on || state=off
   audit_check "firewall global state" on "$state"
   stealth=$(/usr/libexec/ApplicationFirewall/socketfilterfw --getstealthmode 2>&1) || stealth="(unreadable)"
   [[ "$stealth" == *"on"* || "$stealth" == *"enabled"* ]] && stealth=on || stealth=off
   audit_check "firewall stealth mode" on "$stealth"
   # Logging state needs root to read, and the option is not present on every
   # macOS release; report rather than count when it cannot be determined.
   logging=$(/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --getloggingmode 2>&1) || logging=""
   if [[ "$logging" == *"Log mode is on"* ]]; then
      audit_check "firewall logging" on on
   elif [[ "$logging" == *"Log mode is off"* ]]; then
      audit_check "firewall logging" on off
   else
      log_security "AUDIT skip:  firewall logging state not readable on this macOS"
   fi
   local allowsigned
   allowsigned=$(/usr/libexec/ApplicationFirewall/socketfilterfw --getallowsigned 2>&1) || allowsigned="(unreadable)"
   if [[ "$allowsigned" == *"built-in signed software DISABLED"* ]]; then
      audit_check "firewall auto-allow built-in signed" off off
   else
      audit_check "firewall auto-allow built-in signed" off on
   fi
   if [[ "$allowsigned" == *"downloaded signed software DISABLED"* ]]; then
      audit_check "firewall auto-allow downloaded signed" off off
   else
      audit_check "firewall auto-allow downloaded signed" off on
   fi
}

audit_services() {
   local disabled service name state
   if ! disabled=$(/usr/bin/sudo /bin/launchctl print-disabled system 2>/dev/null); then
      log_security "AUDIT skip:  could not read service state (sudo required)"
      return 0
   fi
   for service in "${HARDENED_SERVICES[@]}"; do
      name="${service#system/}"
      if print -r -- "$disabled" | grep -Eq "\"$name\" => (true|disabled)"; then
         state=disabled
      else
         state=enabled
      fi
      audit_check "service $name" disabled "$state"
   done
}

audit_loginwindow() {
   audit_defaults "loginwindow banner" "$LOGIN_MESSAGE" /Library/Preferences/com.apple.loginwindow LoginwindowText
   audit_defaults "guest account disabled" 0 /Library/Preferences/com.apple.loginwindow GuestEnabled
}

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
   local pmset_output="$1" key expected actual sleep disabled
   local -A pmset_expected=(
      displaysleep "$DISPLAY_SLEEP_TIME"
      hibernatemode "$HIBERNATE_MODE"
      destroyfvkeyonstandby 1
      womp 0
   )
   # Same parse as restore_pmset: keys may print capitalized and lines may
   # carry annotations, so require a numeric second column.
   sleep=$(print -r -- "$pmset_output" | awk 'tolower($1) == "sleep" && $2 ~ /^[0-9]+$/ {print $2; exit}')
   disabled=$(print -r -- "$pmset_output" | awk 'tolower($1) == "sleepdisabled" && $2 ~ /^[0-9]+$/ {print $2; exit}')
   # sleep 0 plus SleepDisabled 1 is the never-sleep state bin/neversleep sets
   # on purpose; a half-on state is drift.
   if [[ "$sleep" == 0 && "${disabled:-0}" == 1 ]]; then
      log_security "AUDIT note:  never-sleep on (bin/neversleep: sleep 0, SleepDisabled 1); not counted as drift"
   else
      audit_check "pmset sleep" "$SLEEP_TIME" "${sleep:-(unset)}"
      audit_check "pmset SleepDisabled" 0 "${disabled:-0}"
   fi
   for key in "${(k)pmset_expected[@]}"; do
      expected="${pmset_expected[$key]}"
      actual=$(print -r -- "$pmset_output" | awk -v k="$key" 'tolower($1) == k && $2 ~ /^[0-9]+$/ {print $2; exit}')
      audit_check "pmset $key" "$expected" "${actual:-(unset)}"
   done
}

audit_screen_lock() {
   # "status" itself is a read-only zsh special variable.
   local lock_status idle
   lock_status=$(/usr/sbin/sysadminctl -screenLock status 2>&1) || lock_status=""
   if [[ "$lock_status" == *immediate* ]]; then
      audit_check "screen lock delay" immediate immediate
   else
      audit_check "screen lock delay" immediate "${lock_status:-(unreadable)}"
   fi
   idle=$(/usr/bin/defaults -currentHost read com.apple.screensaver idleTime 2>/dev/null) || idle="(unset)"
   # idleTime 0 is part of the never-sleep state bin/neversleep sets on purpose.
   if [[ "$idle" == 0 ]] && never_sleep_active; then
      log_security "AUDIT note:  never-sleep on (bin/neversleep: screen saver idle 0); not counted as drift"
   else
      audit_check "screen saver idle timer" "$SCREENSAVER_IDLE_SECONDS" "$idle"
   fi
}

audit_security() {
   local policies policy
   if ! policies=$(/usr/bin/pwpolicy -n /Local/Default -getglobalpolicy 2>/dev/null); then
      log_security "AUDIT skip:  could not read password policy"
      return 0
   fi
   for policy in \
      "maxFailedLoginAttempts=5" \
      "minChars=15" \
      "requiresAlpha=1" \
      "requiresNumeric=2" \
      "requiresMixedCase=1" \
      "usingHistory=15"; do
      if print -r -- "$policies" | grep -qF "$policy"; then
         audit_check "pwpolicy $policy" set set
      else
         audit_check "pwpolicy $policy" set "(not set)"
      fi
   done
}

audit_privacy() {
   local quarantine
   audit_defaults "personalized ads disabled" 0 com.apple.AdLib allowApplePersonalizedAdvertising
   audit_defaults "location menu ShowSystemServices" 1 /Library/Preferences/com.apple.locationmenu ShowSystemServices
   # Quarantine is effective unless explicitly overridden to 0, so an unset
   # key (the OS default) is compliant.
   quarantine=$(/usr/bin/defaults read com.apple.LaunchServices LSQuarantine 2>/dev/null) || quarantine="(unset)"
   if [[ "$quarantine" == "0" ]]; then
      audit_check "download quarantine (LSQuarantine)" enabled disabled
   else
      audit_check "download quarantine (LSQuarantine)" enabled enabled
   fi
}

run_audit() {
   AUDIT_DRIFT_COUNT=0
   audit_updates
   audit_firewall
   audit_services
   audit_loginwindow
   audit_power
   audit_screen_lock
   audit_security
   audit_privacy
   report_security_posture
   if ((AUDIT_DRIFT_COUNT > 0)); then
      log_security "Audit found $AUDIT_DRIFT_COUNT setting(s) drifted from the hardened configuration"
      return 1
   fi
   log_security "Audit clean: all hardened settings match"
}

run_hardening() {
   backup_settings || return 1
   configure_updates || return 1
   configure_firewall || return 1
   configure_services || return 1
   configure_loginwindow || return 1
   configure_power || return 1
   configure_screen_lock || return 1
   configure_security || return 1
   configure_privacy || return 1

   # These restarts are required for the changed settings to take effect.
   execute_command "/usr/bin/sudo /usr/bin/killall -HUP cfprefsd" "Refreshing system preferences" || return 1
   execute_command "/usr/bin/sudo /usr/bin/killall SystemUIServer" "Restarting SystemUIServer" || return 1
   execute_command "/usr/bin/sudo /usr/bin/killall Finder" "Restarting Finder" || return 1

   report_security_posture
}

restore_domains() {
   local backup_dir="$1" domain file
   for domain in "${SYSTEM_PREF_DOMAINS[@]}"; do
      file="$backup_dir/${domain:t}.plist"
      if [[ -f "${file}.missing" ]]; then
         execute_command "/usr/bin/sudo /usr/bin/defaults delete $domain 2>/dev/null || true" "Removing $domain (absent before hardening)" || return 1
      elif [[ -f "$file" ]]; then
         execute_command "/usr/bin/sudo /usr/bin/defaults import $domain '$file'" "Restoring $domain" || return 1
      else
         log_security "No backup for $domain; left unchanged"
      fi
   done
   for domain in "${USER_PREF_DOMAINS[@]}"; do
      file="$backup_dir/${domain:t}.plist"
      if [[ -f "${file}.missing" ]]; then
         execute_command "/usr/bin/defaults delete $domain 2>/dev/null || true" "Removing $domain (absent before hardening)" || return 1
      elif [[ -f "$file" ]]; then
         execute_command "/usr/bin/defaults import $domain '$file'" "Restoring $domain" || return 1
      else
         log_security "No backup for $domain; left unchanged"
      fi
   done
}

restore_firewall() {
   local fw_file="$1" state=on
   if grep -q "Firewall is disabled" "$fw_file"; then
      state=off
   fi
   execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate $state" "Restoring firewall state ($state)" || return 1
   # Older releases print "Stealth mode disabled"; macOS 26 prints
   # "Firewall stealth mode is off".
   if grep -Eq "Stealth mode disabled|stealth mode is off" "$fw_file"; then
      execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setstealthmode off" "Restoring stealth mode (off)" || return 1
   fi
   if grep -q "Log mode is off" "$fw_file"; then
      execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setloggingmode off" "Restoring firewall logging (off)" || return 1
   fi
   # Pre-1.3 backups lack the allow-signed lines; leave those states alone.
   if grep -q "built-in signed software ENABLED" "$fw_file"; then
      execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setallowsigned on" "Restoring auto-allow for built-in signed software (on)" || return 1
   fi
   if grep -q "downloaded signed software ENABLED" "$fw_file"; then
      execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setallowsignedapp on" "Restoring auto-allow for downloaded signed software (on)" || return 1
   fi
}

restore_screensaver_idletime() {
   local backup_dir="$1"
   local file="$backup_dir/screensaver_idletime.txt"
   if [[ -f "${file}.missing" ]]; then
      execute_command "/usr/bin/defaults -currentHost delete com.apple.screensaver idleTime 2>/dev/null || true" "Removing screen-saver idle timer (absent before hardening)" || return 1
   elif [[ -f "$file" ]]; then
      local value
      value=$(<"$file")
      if [[ "$value" == <-> ]]; then
         execute_command "/usr/bin/defaults -currentHost write com.apple.screensaver idleTime -int $value" "Restoring screen-saver idle timer ($value)" || return 1
      else
         log_security "Screen-saver idle backup unreadable; left unchanged"
      fi
   else
      log_security "No screen-saver idle backup (pre-1.3 backup?); left unchanged"
   fi
}

restore_services() {
   local disabled_file="$1" service name
   for service in "${HARDENED_SERVICES[@]}"; do
      name="${service#system/}"
      # print-disabled writes "name" => true (or => disabled on newer macOS)
      # for services that were already off before hardening.
      if grep -Eq "\"$name\" => (true|disabled)" "$disabled_file"; then
         log_security "Service $name was disabled before hardening; leaving disabled"
      else
         execute_command "/usr/bin/sudo /bin/launchctl enable $service" "Re-enabling service: $service" || return 1
      fi
   done
}

# Restore each power source (battery, AC, UPS) through its own pmset flag
# from a `pmset -g custom` backup, so per-source values stay distinct.
restore_pmset_custom() {
   local custom_file="$1" flag key value restored=0
   while read -r flag key value; do
      execute_command "/usr/bin/sudo /usr/bin/pmset $flag $key $value" "Restoring pmset $flag $key=$value" || return 1
      restored=$((restored + 1))
   done < <(awk -v keys="${HARDENED_PMSET_KEYS[*]}" '
      BEGIN { n = split(keys, k, " "); for (i = 1; i <= n; i++) want[k[i]] = 1 }
      /^Battery Power:/ { flag = "-b"; next }
      /^AC Power:/ { flag = "-c"; next }
      /^UPS Power:/ { flag = "-u"; next }
      flag != "" && (tolower($1) in want) && $2 ~ /^[0-9]+$/ { print flag, tolower($1), $2 }
   ' "$custom_file")
   if ((restored == 0)); then
      log_security "No hardened pmset keys found in $custom_file; power settings left unchanged"
   fi
}

# Legacy (pre-1.4) backups hold only `pmset -g`, the active source's values;
# they are applied to all sources because nothing better is recorded.
restore_pmset() {
   local pmset_file="$1" key value
   log_security "NOTE: pre-1.4 backup — pmset values from the active power source are applied to all sources"
   for key in "${HARDENED_PMSET_KEYS[@]}"; do
      # pmset -g prints some keys capitalized (DestroyFVKeyOnStandby), may
      # append annotations after the value, and has multi-word lines whose
      # first word collides ("Sleep On Power Button") — require a numeric
      # second column so only the real key/value line matches.
      value=$(awk -v k="$key" 'tolower($1) == k && $2 ~ /^[0-9]+$/ {print $2; exit}' "$pmset_file")
      if [[ "$value" == <-> ]]; then
         execute_command "/usr/bin/sudo /usr/bin/pmset -a $key $value" "Restoring pmset $key=$value" || return 1
      else
         log_security "pmset $key not present in backup; left unchanged"
      fi
   done
}

# SleepDisabled is system-wide, so `pmset -g custom` doesn't record it; it is
# read from the saved `pmset -g`.
restore_sleep_disabled() {
   local pmset_file="$1" value
   value=$(awk 'tolower($1) == "sleepdisabled" && $2 ~ /^[01]$/ {print $2; exit}' "$pmset_file")
   if [[ "$value" == <-> ]]; then
      execute_command "/usr/bin/sudo /usr/bin/pmset -a disablesleep $value" "Restoring disablesleep=$value" || return 1
      verify_sleep_disabled "$value" || return 1
   else
      log_security "SleepDisabled not in backup; left unchanged"
   fi
}

restore_hardening() {
   local backup_dir="$1"
   if [[ ! -d "$backup_dir" ]]; then
      log_security "ERROR: Backup directory not found: $backup_dir"
      return 1
   fi
   log_security "Restoring hardening backup from $backup_dir"

   restore_domains "$backup_dir" || return 1
   if [[ -f "$backup_dir/firewall_backup.txt" ]]; then
      restore_firewall "$backup_dir/firewall_backup.txt" || return 1
   else
      log_security "No firewall backup (pre-1.2 backup?); firewall left unchanged"
   fi
   if [[ -f "$backup_dir/launchctl_disabled.txt" ]]; then
      restore_services "$backup_dir/launchctl_disabled.txt" || return 1
   else
      log_security "No service-state backup (pre-1.2 backup?); services left unchanged"
   fi
   if [[ -f "$backup_dir/pmset_custom_backup.txt" ]]; then
      restore_pmset_custom "$backup_dir/pmset_custom_backup.txt" || return 1
   elif [[ -f "$backup_dir/pmset_backup.txt" ]]; then
      restore_pmset "$backup_dir/pmset_backup.txt" || return 1
   else
      log_security "No pmset backup; power settings left unchanged"
   fi
   if [[ -f "$backup_dir/pmset_backup.txt" ]]; then
      restore_sleep_disabled "$backup_dir/pmset_backup.txt" || return 1
   fi
   restore_screensaver_idletime "$backup_dir" || return 1

   execute_command "/usr/bin/sudo /usr/bin/killall -HUP cfprefsd" "Refreshing system preferences" || return 1
   log_security "NOTE: password policy (pwpolicy) and screen-lock behaviour are not restored automatically"
   log_security "Restore completed"
}

main() {
   HARDENING_USERNAME=$(id -un)

   initialize_logging || {
      print -u2 -- "ERROR: Could not initialize macOS hardening log at $LOG_FILE"
      return 1
   }

   if [[ "${1:-}" == "--audit" ]]; then
      log_security "Starting hardening audit (read-only) for user: $HARDENING_USERNAME"
      check_compatibility || return 1
      run_audit
      return
   fi

   if [[ "${1:-}" == "--restore" ]]; then
      if [[ -z "${2:-}" ]]; then
         print -u2 -- "Usage: $0 --restore <backup-dir>"
         print -u2 -- "Available backups:"
         /bin/ls -1d "$BACKUP_ROOT"/security_backup_* >&2 2>/dev/null || print -u2 -- "  (none)"
         return 1
      fi
      log_security "Starting hardening restore for user: $HARDENING_USERNAME"
      restore_hardening "$2"
      return
   fi

   log_security "Starting macOS hardening for user: $HARDENING_USERNAME"
   check_compatibility || return 1

   if confirm_changes; then
      :
   else
      local confirmation_status=$?
      if [[ $confirmation_status -eq 2 ]]; then
         log_security "Hardening aborted by user"
         return 0
      fi
      return "$confirmation_status"
   fi

   if ! run_hardening; then
      log_security "ERROR: Script execution failed; backup retained at ${LAST_BACKUP_DIR:-$BACKUP_ROOT}"
      log_security "Revert with: $0 --restore ${LAST_BACKUP_DIR:-<backup-dir>}"
      return 1
   fi

   log_security "macOS hardening completed successfully"
   echo "Security hardening completed. Please restart your system."
}

# A sourced hardening file is used only by the focused regression test. zsh
# changes $0 while sourcing, so use its evaluation context rather than $0.
if [[ "$ZSH_EVAL_CONTEXT" != *":file" ]]; then
   main "$@"
fi
