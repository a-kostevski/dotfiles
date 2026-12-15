#!/usr/bin/env bash

# Ubuntu security hardening is intentionally a separate, explicitly requested
# operation — the counterpart of config/macos/harden.zsh. Every required
# command must succeed: a partial hardening run is reported as a failure,
# never as a successful completion.
#
# Usage:
#   harden.sh                        Apply hardening (prompts for confirmation)
#   harden.sh --audit                Report drift from the hardened state (read-only)
#   harden.sh --restore <backup-dir> Revert a previous run from its backup
set -euo pipefail

readonly SCRIPT_VERSION="1.1.0"
readonly SCRIPT_DATE="2026-11-02"
readonly LOGIN_MESSAGE="Hej motherfucker"
readonly LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
readonly LOG_FILE="$LOG_DIR/ubuntu_hardening.log"
readonly BACKUP_ROOT="$LOG_DIR/ubuntu-hardening"

# Named 01-* because sshd honors the FIRST occurrence of an option, and
# Ubuntu's stock sshd_config includes sshd_config.d/*.conf lexically before
# its own settings — 01- must sort ahead of cloud-init's 50-cloud-init.conf
# for these values to win.
readonly SSHD_DROPIN="/etc/ssh/sshd_config.d/01-dotfiles-hardening.conf"
readonly SYSCTL_DROPIN="/etc/sysctl.d/99-dotfiles-hardening.conf"
readonly APT_AUTO_UPGRADES="/etc/apt/apt.conf.d/20auto-upgrades"
readonly ISSUE_NET="/etc/issue.net"
readonly APPORT_DEFAULT="/etc/default/apport"
readonly MOTD_NEWS_DEFAULT="/etc/default/motd-news"

# Every file this script writes or edits, backed up individually so --restore
# can put the exact previous content back (or delete what did not exist).
readonly -a HARDENED_FILES=(
  "$APT_AUTO_UPGRADES"
  "$SSHD_DROPIN"
  "$SYSCTL_DROPIN"
  "$ISSUE_NET"
  "$APPORT_DEFAULT"
  "$MOTD_NEWS_DEFAULT"
)

# Inbound-listening units this script disables — the analog of the launchd
# services the macOS script turns off (screen sharing, smbd, nfsd, ...).
# The ssh unit is deliberately excluded: disabling it from a hardening run
# could lock out an active session; sshd is hardened via its drop-in instead.
readonly -a HARDENED_SERVICES=(
  avahi-daemon.socket
  avahi-daemon.service
  cups.socket
  cups.service
  cups-browsed.service
  rpcbind.socket
  rpcbind.service
  smbd.service
  nmbd.service
  nfs-server.service
)

# Units configure_privacy disables; backed up alongside HARDENED_SERVICES so
# --restore re-enables them, but not part of the inbound-service audit.
readonly -a PRIVACY_UNITS=(
  apport.service
  motd-news.timer
)

# Ordered key=value list: generates the sysctl drop-in and drives the audit.
# accept_ra is deliberately not touched — forcing it off breaks IPv6 on
# networks that configure hosts via router advertisements.
readonly -a SYSCTL_SETTINGS=(
  "kernel.dmesg_restrict=1"
  "kernel.kptr_restrict=2"
  "kernel.yama.ptrace_scope=1"
  "fs.protected_hardlinks=1"
  "fs.protected_symlinks=1"
  "fs.protected_fifos=1"
  "fs.protected_regular=2"
  "net.ipv4.tcp_syncookies=1"
  "net.ipv4.conf.all.rp_filter=1"
  "net.ipv4.conf.default.rp_filter=1"
  "net.ipv4.conf.all.accept_redirects=0"
  "net.ipv4.conf.default.accept_redirects=0"
  "net.ipv4.conf.all.secure_redirects=0"
  "net.ipv4.conf.all.send_redirects=0"
  "net.ipv4.conf.default.send_redirects=0"
  "net.ipv4.conf.all.accept_source_route=0"
  "net.ipv4.conf.default.accept_source_route=0"
  "net.ipv4.conf.all.log_martians=1"
  "net.ipv4.icmp_echo_ignore_broadcasts=1"
  "net.ipv4.icmp_ignore_bogus_error_responses=1"
  "net.ipv6.conf.all.accept_redirects=0"
  "net.ipv6.conf.default.accept_redirects=0"
  "net.ipv6.conf.all.accept_source_route=0"
  "net.ipv6.conf.default.accept_source_route=0"
)

LAST_BACKUP_DIR=""
HARDENING_USERNAME=""
AUDIT_DRIFT_COUNT=0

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
  printf '%s\n' "[$timestamp] $1" | tee -a "$LOG_FILE"
  # syslog is useful when it is available, but it is not a hardening action
  # and must not hide the result of the command being logged.
  command -v logger >/dev/null 2>&1 && logger -p security.info "Ubuntu hardening: $1" || true
}

check_compatibility() {
  local os_id="" os_like=""
  if [[ -r /etc/os-release ]]; then
    os_id=$(. /etc/os-release && printf '%s' "${ID:-}")
    os_like=$(. /etc/os-release && printf '%s' "${ID_LIKE:-}")
  fi
  if [[ "$os_id" != "ubuntu" && "$os_id" != "debian" && "$os_like" != *debian* ]]; then
    log_security "ERROR: Unsupported distribution (need Ubuntu/Debian, found '${os_id:-unknown}')"
    return 1
  fi
  # Service and sshd handling below assume systemd is PID 1.
  if [[ ! -d /run/systemd/system ]]; then
    log_security "ERROR: systemd is required for hardening (no /run/systemd/system)"
    return 1
  fi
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

# Install content as a root-owned 0644 file without a sudo output redirect
# (which would run as the invoking user, not root).
write_root_file() {
  local target="$1" content="$2"
  local tmp
  tmp=$(mktemp) || return 1
  printf '%s\n' "$content" >"$tmp" || {
    rm -f "$tmp"
    return 1
  }
  # Owner/group default to the effective user — root under sudo.
  if ! sudo install -m 0644 "$tmp" "$target"; then
    rm -f "$tmp"
    log_security "ERROR: Could not write $target"
    return 1
  fi
  rm -f "$tmp"
}

# systemctl is-enabled exits nonzero for "disabled", so the state must come
# from its output; an empty result means the unit does not exist here.
unit_state() {
  local state
  state=$(systemctl is-enabled "$1" 2>/dev/null) || true
  printf '%s' "${state:-not-found}"
}

unit_active() {
  local state
  state=$(systemctl is-active "$1" 2>/dev/null) || true
  printf '%s' "${state:-unknown}"
}

sshd_available() {
  [[ -x /usr/sbin/sshd ]] || command -v sshd >/dev/null 2>&1
}

# sshd -t/-T abort on a missing privilege-separation directory. Under socket
# activation (Ubuntu 22.10+) /run/sshd exists only while ssh.service runs.
ensure_sshd_runtime_dir() {
  [[ -d /run/sshd ]] || sudo install -d -m 0755 /run/sshd
}

# Effective sshd configuration for the invoking user, so Match blocks
# (including this script's own) are evaluated.
sshd_effective_config_for_user() {
  sudo sshd -T -C "user=$HARDENING_USERNAME,host=localhost,addr=127.0.0.1" 2>/dev/null
}

# Every port sshd listens on. listenaddress lines carry the real port per
# address; Port alone misses "ListenAddress host:port".
sshd_ports() {
  local config
  config=$(sudo sshd -T 2>/dev/null) || return 1
  printf '%s\n' "$config" \
    | awk '$1 == "listenaddress" {n = split($2, a, ":"); print a[n]}' \
    | sort -un
}

# Ubuntu names the unit ssh.service; sshd.service is only an alias while it
# is enabled, which socket activation leaves it not.
sshd_unit() {
  local unit
  for unit in ssh.service sshd.service; do
    if [[ "$(unit_state "$unit")" != "not-found" ]]; then
      printf '%s' "$unit"
      return 0
    fi
  done
  return 1
}

# try-reload-or-restart is a no-op for an inactive unit: under socket
# activation each new connection starts a fresh sshd that reads the new
# config, whereas a plain reload fails with "not active".
reload_sshd() {
  local unit
  if ! unit=$(sshd_unit); then
    log_security "ERROR: No ssh/sshd systemd unit found"
    return 1
  fi
  execute_command "sudo systemctl try-reload-or-restart '$unit'" "Reloading sshd ($unit)"
}

# The invoking user's effective AuthorizedKeysFile paths, with %h/%u/%U/%%
# expanded; relative entries are relative to the home directory.
authorized_keys_files() {
  local config entry uid
  config=$(sshd_effective_config_for_user) || return 1
  uid=$(id -u)
  local -a entries=()
  read -r -a entries <<<"$(printf '%s\n' "$config" \
    | awk '$1 == "authorizedkeysfile" {$1 = ""; print; exit}')"
  for entry in "${entries[@]}"; do
    [[ "$entry" == none ]] && continue
    entry=${entry//%%/$'\x01'}
    entry=${entry//%h/$HOME}
    entry=${entry//%u/$HARDENING_USERNAME}
    entry=${entry//%U/$uid}
    entry=${entry//$'\x01'/%}
    [[ "$entry" == /* ]] || entry="$HOME/$entry"
    printf '%s\n' "$entry"
  done
}

# Password authentication is only turned off when a usable public key is
# already authorized in a file sshd actually reads — the same lockout caution
# the macOS script applies by never touching Remote Login.
ssh_keys_present() {
  local files file
  files=$(authorized_keys_files) || return 1
  while IFS= read -r file; do
    [[ -n "$file" && -s "$file" ]] || continue
    if grep -Eqv '^[[:space:]]*(#|$)' "$file"; then
      return 0
    fi
  done <<<"$files"
  return 1
}

sshd_dropin_content() {
  cat <<EOF
# Managed by dotfiles Ubuntu hardening v$SCRIPT_VERSION — regenerate with
# config/ubuntu/harden.sh; do not edit in place.
Banner $ISSUE_NET
PermitRootLogin no
PermitEmptyPasswords no
MaxAuthTries 4
LoginGraceTime 30
X11Forwarding no
ClientAliveInterval 300
ClientAliveCountMax 2
EOF
  # Scoped to the account whose keys were verified: other accounts may
  # still log in with passwords. A Match block runs to the end of its file,
  # so it must stay last.
  if ssh_keys_present; then
    printf '%s\n' \
      "Match User $HARDENING_USERNAME" \
      "    PasswordAuthentication no" \
      "    KbdInteractiveAuthentication no"
  fi
}

sysctl_dropin_content() {
  printf '%s\n' \
    "# Managed by dotfiles Ubuntu hardening v$SCRIPT_VERSION — regenerate with" \
    "# config/ubuntu/harden.sh; do not edit in place." \
    "${SYSCTL_SETTINGS[@]}"
}

apt_auto_upgrades_content() {
  cat <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF
}

# One value from a ufw KEY=value config file, quotes stripped.
ufw_conf_value() {
  local file="$1" key="$2"
  [[ -r "$file" ]] || return 0
  sed -n "s/^${key}=\"\{0,1\}\([A-Za-z]*\)\"\{0,1\}[[:space:]]*\$/\1/p" "$file" | head -n1
}

# Default policies and log level as `<incoming|outgoing|logging> <value>`
# lines. Read from ufw's config files: `ufw status` prints none of them while
# the firewall is inactive.
ufw_policy_snapshot() {
  local pair value policy
  for pair in incoming:DEFAULT_INPUT_POLICY outgoing:DEFAULT_OUTPUT_POLICY; do
    value=$(ufw_conf_value /etc/default/ufw "${pair#*:}")
    case "$value" in
      DROP) policy=deny ;;
      ACCEPT) policy=allow ;;
      REJECT) policy=reject ;;
      *) continue ;;
    esac
    printf '%s %s\n' "${pair%%:*}" "$policy"
  done
  value=$(ufw_conf_value /etc/ufw/ufw.conf LOGLEVEL)
  if [[ -n "$value" ]]; then
    printf 'logging %s\n' "$value"
  fi
}

# Back up the mutable state before changing it. The backup directory is owned
# by the invoking user, never root, so it can be created before sudo work.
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

  # All hardened files are world-readable under /etc, so plain cp suffices;
  # a .missing marker records absence so restore deletes rather than imports.
  local file dest
  for file in "${HARDENED_FILES[@]}"; do
    dest="$backup_dir/$(basename "$file")"
    if [[ -f "$file" ]]; then
      cp "$file" "$dest" || {
        log_security "ERROR: Failed to back up $file"
        return 1
      }
    else
      : >"${dest}.missing"
    fi
  done

  local fw_state
  if ! fw_state=$(sudo ufw status verbose 2>&1); then
    log_security "ERROR: Failed to back up firewall state"
    return 1
  fi
  printf '%s\n' "$fw_state" >"$backup_dir/ufw_backup.txt"
  ufw_policy_snapshot >"$backup_dir/ufw_policy.txt" || {
    log_security "ERROR: Failed to back up ufw default policies"
    return 1
  }

  # `<unit> <enablement> <active-state>`: restore needs both to put a unit
  # back as it was (enabled units restart; running-but-static ones start).
  local unit
  for unit in "${HARDENED_SERVICES[@]}" "${PRIVACY_UNITS[@]}"; do
    printf '%s %s %s\n' "$unit" "$(unit_state "$unit")" "$(unit_active "$unit")"
  done >"$backup_dir/services_backup.txt"
}

# Request user confirmation. Return 2 for an intentional abort, and 1 when
# confirmation could not be read so callers never mistake EOF for approval.
confirm_changes() {
  local response
  echo "This script will modify system security settings."
  echo "Version: $SCRIPT_VERSION (Updated: $SCRIPT_DATE)"
  if ! read -r -p "Do you want to continue? (y/N) " response; then
    log_security "ERROR: Could not read hardening confirmation"
    return 1
  fi
  [[ "$response" =~ ^[Yy]$ ]] || return 2
}

# Unattended security updates — the analog of macOS SoftwareUpdate automation.
# Only the apt configuration is written here; report_security_posture warns
# when the unattended-upgrades package itself is missing.
configure_updates() {
  log_security "Executing: Configuring unattended apt upgrades"
  write_root_file "$APT_AUTO_UPGRADES" "$(apt_auto_upgrades_content)" || return 1
}

# Open every port sshd listens on, so neither the current session nor the
# next login is cut off. Rules that did not exist before are recorded in the
# backup so --restore can delete exactly those.
allow_ssh_ports() {
  local ports port spec existing
  ensure_sshd_runtime_dir || return 1
  if ! ports=$(sshd_ports) || [[ -z "$ports" ]]; then
    log_security "ERROR: Could not determine sshd listening ports; refusing to enable default-deny"
    return 1
  fi
  existing=$(sudo ufw show added 2>/dev/null) || existing=""
  while IFS= read -r port; do
    if [[ "$port" == 22 ]] && sudo ufw app info OpenSSH >/dev/null 2>&1; then
      spec=OpenSSH
    else
      spec="$port/tcp"
    fi
    if grep -qxF "ufw allow $spec" <<<"$existing"; then
      log_security "Inbound SSH ($spec) already allowed"
      continue
    fi
    execute_command "sudo ufw allow '$spec'" "Allowing inbound SSH ($spec)" || return 1
    printf '%s\n' "$spec" >>"$LAST_BACKUP_DIR/ufw_added_rules.txt" || return 1
  done <<<"$ports"
}

# Firewall: default-deny inbound with logging, like the macOS application
# firewall plus stealth. SSH is allowed BEFORE the deny default lands — on an
# already-active ufw that default applies immediately.
configure_firewall() {
  if [[ ! -x /usr/sbin/ufw ]] && ! command -v ufw >/dev/null 2>&1; then
    log_security "ERROR: ufw is not installed (sudo apt-get install ufw)"
    return 1
  fi
  if sshd_available; then
    allow_ssh_ports || return 1
  fi
  execute_command "sudo ufw default deny incoming" "Denying inbound traffic by default" || return 1
  execute_command "sudo ufw default allow outgoing" "Allowing outbound traffic by default" || return 1
  execute_command "sudo ufw logging on" "Enabling firewall logging" || return 1
  execute_command "sudo ufw --force enable" "Enabling firewall" || return 1
}

# Inbound-listening system services
configure_services() {
  local unit state
  for unit in "${HARDENED_SERVICES[@]}"; do
    state=$(unit_state "$unit")
    case "$state" in
      not-found)
        log_security "Service $unit not present; skipping"
        ;;
      masked)
        log_security "Service $unit already masked; skipping"
        ;;
      *)
        execute_command "sudo systemctl disable --now '$unit'" "Disabling service: $unit" || return 1
        ;;
    esac
  done
}

# Pre-authentication banner, shown on console and (via the sshd drop-in)
# to SSH clients — the loginwindow banner analog.
configure_banner() {
  log_security "Executing: Setting pre-login banner"
  write_root_file "$ISSUE_NET" "$LOGIN_MESSAGE" || return 1
}

# sshd hardening via drop-in. The configuration is validated with sshd -t
# before reload, and the drop-in is removed again if validation fails, so a
# bad config can never strand the next connection attempt.
configure_sshd() {
  if ! sshd_available; then
    log_security "OpenSSH server not installed; skipping sshd hardening"
    return 0
  fi
  ensure_sshd_runtime_dir || return 1
  log_security "Executing: Writing sshd hardening drop-in"
  if ssh_keys_present; then
    log_security "Authorized keys found; disabling SSH password authentication for $HARDENING_USERNAME only"
  else
    log_security "No authorized keys found; leaving SSH password authentication unchanged"
  fi
  write_root_file "$SSHD_DROPIN" "$(sshd_dropin_content)" || return 1
  if ! sudo sshd -t; then
    log_security "ERROR: sshd rejected the hardened configuration; removing drop-in"
    sudo rm -f "$SSHD_DROPIN"
    return 1
  fi
  # reload re-reads the config without terminating established sessions.
  reload_sshd || return 1
}

# Kernel and network stack hardening
configure_sysctl() {
  log_security "Executing: Writing kernel/network sysctl drop-in"
  write_root_file "$SYSCTL_DROPIN" "$(sysctl_dropin_content)" || return 1
  # -e skips keys this kernel does not expose (e.g. ipv6 disabled) instead
  # of failing the whole run over an inapplicable setting.
  execute_command "sudo sysctl -e -p '$SYSCTL_DROPIN' >/dev/null" "Applying sysctl settings" || return 1
}

# Set key=0/ENABLED=0 style flags in an /etc/default file, appending the key
# when the distribution template does not carry it yet.
disable_default_flag() {
  local file="$1" key="$2" desc="$3"
  [[ -f "$file" ]] || {
    log_security "$file not present; skipping: $desc"
    return 0
  }
  log_security "Executing: $desc"
  local content
  content=$(awk -v k="$key" \
    'index($0, k"=") == 1 {print k"=0"; found=1; next} {print} END {if (!found) print k"=0"}' \
    "$file") || return 1
  write_root_file "$file" "$content" || return 1
}

# Privacy: crash reporting and MOTD phone-home — the ad-tracking analog.
configure_privacy() {
  disable_default_flag "$APPORT_DEFAULT" "enabled" "Disabling apport crash reporting" || return 1
  if [[ "$(unit_state apport.service)" != "not-found" ]]; then
    execute_command "sudo systemctl disable --now apport.service" "Stopping apport service" || return 1
  fi
  disable_default_flag "$MOTD_NEWS_DEFAULT" "ENABLED" "Disabling motd-news" || return 1
  if [[ "$(unit_state motd-news.timer)" != "not-found" ]]; then
    execute_command "sudo systemctl disable --now motd-news.timer" "Stopping motd-news timer" || return 1
  fi
}

# Read-only posture checks for controls this script must not toggle itself
# (disk encryption is an install-time decision; AppArmor and pwquality are
# package-level concerns). Reported so gaps are visible; never fatal.
report_security_posture() {
  if command -v aa-enabled >/dev/null 2>&1 && aa-enabled >/dev/null 2>&1; then
    log_security "Posture: AppArmor is enabled"
  else
    log_security "WARNING: AppArmor does not appear to be enabled"
  fi
  if grep -q crypt < <(lsblk --noheadings -o TYPE 2>/dev/null); then
    log_security "Posture: block-level encryption (LUKS) detected"
  else
    log_security "WARNING: no encrypted block device detected (full-disk encryption is an install-time choice)"
  fi
  local pkg
  for pkg in unattended-upgrades libpam-pwquality; do
    if dpkg -s "$pkg" >/dev/null 2>&1; then
      log_security "Posture: $pkg is installed"
    else
      log_security "WARNING: $pkg is not installed (sudo apt-get install $pkg)"
    fi
  done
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

audit_updates() {
  # apt-config reports the effective merged value, not just this file's.
  local key value
  for key in "APT::Periodic::Update-Package-Lists" "APT::Periodic::Unattended-Upgrade"; do
    value=$(apt-config dump --format '%v%n' "$key" 2>/dev/null) || value=""
    audit_check "apt $key" 1 "${value:-(unset)}"
  done
}

audit_firewall() {
  local fw
  if ! fw=$(sudo ufw status verbose 2>/dev/null); then
    log_security "AUDIT skip:  could not read ufw state (sudo required)"
    return 0
  fi
  local state=inactive logging=off default=allow
  [[ "$fw" == *"Status: active"* ]] && state=active
  audit_check "ufw state" active "$state"
  [[ "$fw" == *"deny (incoming)"* ]] && default=deny
  audit_check "ufw default incoming" deny "$default"
  [[ "$fw" == *"Logging: on"* ]] && logging=on
  audit_check "ufw logging" on "$logging"
}

audit_services() {
  local unit state
  for unit in "${HARDENED_SERVICES[@]}"; do
    state=$(unit_state "$unit")
    if [[ "$state" == "not-found" ]]; then
      log_security "AUDIT skip:  service $unit not present"
      continue
    fi
    [[ "$state" == "masked" ]] && state=disabled
    audit_check "service $unit" disabled "$state"
  done
}

audit_banner() {
  if [[ -f "$ISSUE_NET" ]] && grep -qF "$LOGIN_MESSAGE" "$ISSUE_NET"; then
    audit_check "pre-login banner" set set
  else
    audit_check "pre-login banner" set "(not set)"
  fi
}

audit_sshd() {
  if ! sshd_available; then
    log_security "AUDIT skip:  OpenSSH server not installed"
    return 0
  fi
  if [[ -f "$SSHD_DROPIN" ]]; then
    audit_check "sshd hardening drop-in" present present
  else
    audit_check "sshd hardening drop-in" present "(missing)"
  fi
  # sshd -T prints the EFFECTIVE value after all includes — this catches a
  # later file overriding the drop-in, which a file grep would miss.
  local effective
  if ! effective=$(sudo sshd -T 2>/dev/null); then
    log_security "AUDIT skip:  could not read effective sshd configuration"
    return 0
  fi
  local key expected actual
  while read -r key expected; do
    actual=$(printf '%s\n' "$effective" | awk -v k="$key" '$1 == k {print $2; exit}')
    audit_check "sshd $key" "$expected" "${actual:-(unset)}"
  done <<EOF
permitrootlogin no
permitemptypasswords no
maxauthtries 4
x11forwarding no
EOF
  # Password auth is disabled per user (Match block), so evaluate it as the
  # invoking user would connect.
  local user_effective
  if ssh_keys_present && user_effective=$(sshd_effective_config_for_user); then
    actual=$(printf '%s\n' "$user_effective" | awk '$1 == "passwordauthentication" {print $2; exit}')
    audit_check "sshd passwordauthentication ($HARDENING_USERNAME)" no "${actual:-(unset)}"
  fi
}

audit_sysctl() {
  local entry key expected actual
  for entry in "${SYSCTL_SETTINGS[@]}"; do
    key="${entry%%=*}"
    expected="${entry#*=}"
    if [[ ! -e "/proc/sys/${key//.//}" ]]; then
      log_security "AUDIT skip:  sysctl $key not exposed by this kernel"
      continue
    fi
    actual=$(sysctl -n "$key" 2>/dev/null) || actual="(unreadable)"
    audit_check "sysctl $key" "$expected" "$actual"
  done
}

audit_privacy() {
  local file key
  for file in "$APPORT_DEFAULT" "$MOTD_NEWS_DEFAULT"; do
    key=enabled
    [[ "$file" == "$MOTD_NEWS_DEFAULT" ]] && key=ENABLED
    if [[ ! -f "$file" ]]; then
      log_security "AUDIT skip:  $file not present"
      continue
    fi
    if grep -q "^${key}=0" "$file"; then
      audit_check "$(basename "$file") $key" 0 0
    else
      local current
      # grep exits 1 for a missing key; under pipefail + errexit that would
      # kill the audit, so treat it as unset.
      current=$(grep "^${key}=" "$file" | head -n1) || current=""
      audit_check "$(basename "$file") $key" 0 "${current:-(unset)}"
    fi
  done
}

run_audit() {
  AUDIT_DRIFT_COUNT=0
  audit_updates
  audit_firewall
  audit_services
  audit_banner
  audit_sshd
  audit_sysctl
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
  configure_banner || return 1
  configure_sshd || return 1
  configure_sysctl || return 1
  configure_privacy || return 1
  report_security_posture
}

restore_files() {
  local backup_dir="$1" file src
  for file in "${HARDENED_FILES[@]}"; do
    src="$backup_dir/$(basename "$file")"
    if [[ -f "${src}.missing" ]]; then
      execute_command "sudo rm -f '$file'" "Removing $file (absent before hardening)" || return 1
    elif [[ -f "$src" ]]; then
      log_security "Executing: Restoring $file"
      write_root_file "$file" "$(cat "$src")" || return 1
    else
      log_security "No backup for $file; left unchanged"
    fi
  done
}

restore_firewall() {
  local backup_dir="$1"
  local fw_file="$backup_dir/ufw_backup.txt"
  local policy_file="$backup_dir/ufw_policy.txt"
  local rules_file="$backup_dir/ufw_added_rules.txt"
  local spec what value

  # Policies before rule removal: if incoming was allowed before, SSH is
  # reachable again before its explicit rule disappears.
  if [[ -f "$policy_file" ]]; then
    while read -r what value; do
      case "$what" in
        incoming | outgoing)
          execute_command "sudo ufw default '$value' '$what'" "Restoring ufw default $what policy ($value)" || return 1
          ;;
        logging)
          execute_command "sudo ufw logging '$value'" "Restoring ufw logging ($value)" || return 1
          ;;
      esac
    done <"$policy_file"
  else
    # Pre-1.1 backups: only the logging state shown by an active ufw.
    log_security "No ufw policy backup (pre-1.1 backup?); default policies left unchanged"
    if grep -q "Logging: off" "$fw_file"; then
      execute_command "sudo ufw logging off" "Restoring firewall logging (off)" || return 1
    fi
  fi

  # Only the SSH rules this run added; pre-existing rules stay.
  if [[ -f "$rules_file" ]]; then
    while IFS= read -r spec; do
      [[ -n "$spec" ]] || continue
      execute_command "sudo ufw delete allow '$spec'" "Removing SSH rule added by hardening ($spec)" || return 1
    done <"$rules_file"
  fi

  if grep -q "Status: inactive" "$fw_file"; then
    execute_command "sudo ufw --force disable" "Restoring firewall state (inactive)" || return 1
  fi
}

restore_services() {
  local services_file="$1" unit state active
  # Pre-1.1 backups have no active-state column; $active is then empty.
  while read -r unit state active; do
    [[ -z "$unit" ]] && continue
    if [[ "$state" == "enabled" ]]; then
      execute_command "sudo systemctl enable --now '$unit'" "Re-enabling service: $unit" || return 1
    elif [[ "$active" == "active" ]]; then
      execute_command "sudo systemctl start '$unit'" "Restarting service: $unit (was running while '$state')" || return 1
    else
      log_security "Service $unit was '$state' before hardening; leaving as is"
    fi
  done <"$services_file"
}

restore_hardening() {
  local backup_dir="$1"
  if [[ ! -d "$backup_dir" ]]; then
    log_security "ERROR: Backup directory not found: $backup_dir"
    return 1
  fi
  log_security "Restoring hardening backup from $backup_dir"

  restore_files "$backup_dir" || return 1
  if [[ -f "$backup_dir/ufw_backup.txt" ]]; then
    restore_firewall "$backup_dir" || return 1
  else
    log_security "No firewall backup; firewall left unchanged"
  fi
  if [[ -f "$backup_dir/services_backup.txt" ]]; then
    restore_services "$backup_dir/services_backup.txt" || return 1
  else
    log_security "No service-state backup; services left unchanged"
  fi

  if sshd_available && [[ -f /etc/ssh/sshd_config ]]; then
    ensure_sshd_runtime_dir || return 1
    if sudo sshd -t; then
      reload_sshd || return 1
    else
      log_security "WARNING: restored sshd configuration failed validation; not reloading"
    fi
  fi
  if [[ ! -f "$SYSCTL_DROPIN" ]]; then
    # The drop-in was deleted; re-apply the distribution defaults that remain.
    execute_command "sudo sysctl --system >/dev/null" "Re-applying system sysctl defaults" || return 1
  fi
  log_security "Restore completed"
}

main() {
  HARDENING_USERNAME=$(id -un)

  initialize_logging || {
    printf '%s\n' "ERROR: Could not initialize Ubuntu hardening log at $LOG_FILE" >&2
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
      printf '%s\n' "Usage: $0 --restore <backup-dir>" >&2
      printf '%s\n' "Available backups:" >&2
      ls -1d "$BACKUP_ROOT"/security_backup_* >&2 2>/dev/null || printf '%s\n' "  (none)" >&2
      return 1
    fi
    log_security "Starting hardening restore for user: $HARDENING_USERNAME"
    restore_hardening "$2"
    return
  fi

  log_security "Starting Ubuntu hardening for user: $HARDENING_USERNAME"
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

  log_security "Ubuntu hardening completed successfully"
  echo "Security hardening completed. Some sshd changes apply to new sessions only."
}

# A sourced hardening file is used only by focused regression checks.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
