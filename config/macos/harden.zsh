#!/usr/bin/env zsh

# macOS security hardening is intentionally a separate, explicitly requested
# operation. Every required command must succeed: a partial hardening run is
# reported as a failure, never as a successful completion.
#
# Usage:
#   harden.zsh                        Apply hardening (prompts for confirmation)
#   harden.zsh --restore <backup-dir> Revert a previous run from its backup
set -euo pipefail

readonly SCRIPT_VERSION="1.2.0"
readonly SCRIPT_DATE="2026-07-18"
readonly MIN_MACOS_VERSION="10.15"
readonly LOGIN_MESSAGE="This system is monitored and restricted to authorized users only."
readonly LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
readonly LOG_FILE="$LOG_DIR/macos_hardening.log"
readonly BACKUP_ROOT="$LOG_DIR/macos-hardening"
readonly SLEEP_TIME=15
readonly DISPLAY_SLEEP_TIME=10
readonly HIBERNATE_MODE=25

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
)
readonly -a HARDENED_PMSET_KEYS=(sleep displaysleep hibernatemode destroyfvkeyonstandby womp)

typeset -g LAST_BACKUP_DIR=""
typeset -g HARDENING_USERNAME=""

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
# so restore deletes the domain rather than importing an empty plist.
backup_domain() {
   local use_sudo="$1" domain="$2" dest="$3"
   local -a runner=()
   if [[ "$use_sudo" == sudo ]]; then
      runner=(/usr/bin/sudo)
   fi
   # defaults export succeeds for a nonexistent domain, emitting an empty
   # dict, so absence must be detected from the exported content.
   if ! "${runner[@]}" /usr/bin/defaults export "$domain" - >"$dest" 2>/dev/null \
      || ! grep -q "<key>" "$dest"; then
      rm -f "$dest"
      : >"${dest}.missing"
   fi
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
   if ! pmset -g >"$backup_dir/pmset_backup.txt"; then
      log_security "ERROR: Failed to back up power-management settings"
      return 1
   fi

   local domain
   for domain in "${SYSTEM_PREF_DOMAINS[@]}"; do
      backup_domain sudo "$domain" "$backup_dir/${domain:t}.plist"
   done
   for domain in "${USER_PREF_DOMAINS[@]}"; do
      backup_domain nosudo "$domain" "$backup_dir/${domain:t}.plist"
   done

   if ! {
      /usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate
      /usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --getstealthmode
      /usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --getloggingmode
   } >"$backup_dir/firewall_backup.txt" 2>&1; then
      log_security "ERROR: Failed to back up firewall state"
      return 1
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
   execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setloggingmode on" "Enabling firewall logging" || return 1
   execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setloggingopt detail" "Setting detailed logging" || return 1
}

# System services. Remote Login (system/com.openssh.sshd) is deliberately not
# touched here: disabling it from a hardening run could lock out an active ssh
# session; turn it off manually in System Settings if unused.
configure_services() {
   local services=(
      "system/com.apple.ODSAgent"
      "system/com.apple.screensharing"
      "system/com.apple.smbd"
      "system/com.apple.nfsd"
   )
   local service

   for service in "${services[@]}"; do
      execute_command "/usr/bin/sudo /bin/launchctl disable $service" "Disabling service: $service" || return 1
   done
}

# Login window: banner and no guest account
configure_loginwindow() {
   execute_command "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.loginwindow LoginwindowText -string \"$LOGIN_MESSAGE\"" "Setting login window banner" || return 1
   execute_command "/usr/bin/sudo /usr/bin/defaults write /Library/Preferences/com.apple.loginwindow GuestEnabled -bool false" "Disabling guest account" || return 1
}

# Power management: sleep timers, secure hibernation (memory is written to
# disk and the FileVault key is evicted on standby), and no wake-on-LAN.
configure_power() {
   execute_command "/usr/bin/sudo /usr/bin/pmset -a sleep $SLEEP_TIME displaysleep $DISPLAY_SLEEP_TIME" "Setting sleep timers" || return 1
   execute_command "/usr/bin/sudo /usr/bin/pmset -a hibernatemode $HIBERNATE_MODE" "Enabling secure hibernation" || return 1
   execute_command "/usr/bin/sudo /usr/bin/pmset -a destroyfvkeyonstandby 1" "Evicting FileVault key on standby" || return 1
   execute_command "/usr/bin/sudo /usr/bin/pmset -a womp 0" "Disabling wake on network access" || return 1
}

# Require the password immediately when the screen locks. The old
# com.apple.screensaver askForPassword defaults are ignored on Ventura+;
# sysadminctl is the supported path and prompts for the user's password.
configure_screen_lock() {
   execute_command "/usr/sbin/sysadminctl -screenLock immediate -password -" "Requiring password immediately on screen lock" || return 1
}

# Security settings. pwpolicy -setglobalpolicy is deprecated; configuration
# profiles are the supported path for password policy on current macOS, but
# the tool still applies these to local accounts.
configure_security() {
   local password_policies=(
      "maxFailedLoginAttempts=5"
      "policyAttributeMinutesUntilFailedAuthenticationReset=15"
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
}

# Read-only posture checks for controls this script must not toggle itself
# (FileVault enrollment is interactive; SIP and Gatekeeper are system-level
# switches). Reported so drift is visible; never fatal.
report_security_posture() {
   local filevault sip gatekeeper
   filevault=$(/usr/bin/fdesetup status 2>&1) || true
   sip=$(/usr/bin/csrutil status 2>&1) || true
   gatekeeper=$(/usr/sbin/spctl --status 2>&1) || true
   log_security "Posture: $filevault"
   log_security "Posture: $sip"
   log_security "Posture: $gatekeeper"
   [[ "$filevault" == *"On"* ]] || log_security "WARNING: FileVault is not enabled (System Settings > Privacy & Security, or fdesetup enable)"
   [[ "$sip" == *"enabled"* ]] || log_security "WARNING: System Integrity Protection is not enabled"
   [[ "$gatekeeper" == *"enabled"* ]] || log_security "WARNING: Gatekeeper assessments are not enabled"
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
   if grep -q "Stealth mode disabled" "$fw_file"; then
      execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setstealthmode off" "Restoring stealth mode (off)" || return 1
   fi
   if grep -q "Log mode is off" "$fw_file"; then
      execute_command "/usr/bin/sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setloggingmode off" "Restoring firewall logging (off)" || return 1
   fi
}

restore_services() {
   local disabled_file="$1" service name
   for service in system/com.apple.ODSAgent system/com.apple.screensharing system/com.apple.smbd system/com.apple.nfsd; do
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

restore_pmset() {
   local pmset_file="$1" key value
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
   if [[ -f "$backup_dir/pmset_backup.txt" ]]; then
      restore_pmset "$backup_dir/pmset_backup.txt" || return 1
   else
      log_security "No pmset backup; power settings left unchanged"
   fi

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
