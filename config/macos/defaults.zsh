#!/bin/zsh

set -euo pipefail

plistbuddy() {
  /usr/libexec/PlistBuddy "$@"
}

set_plist_value() {
  local plist="$1"
  local path="$2"
  local type="$3"
  local value="$4"

  # PlistBuddy's Set preserves the existing value type; only Add accepts an
  # explicit type for a missing key.
  plistbuddy -c "Set ${path} ${value}" "$plist" \
    || plistbuddy -c "Add ${path} ${type} ${value}" "$plist"
}

# Some preference domains (com.apple.universalaccess, com.apple.Safari) are
# TCC-protected: writes fail unless the invoking terminal has Full Disk
# Access. Skip them with a notice instead of aborting the run under set -e.
defaults_write_protected() {
  defaults write "$@" 2>/dev/null \
    || echo "Skipped (needs Full Disk Access): defaults write $*"
}

ensure_plist_dict() {
  local plist="$1"
  local path="$2"

  plistbuddy -c "Print ${path}" "$plist" >/dev/null 2>&1 \
    || plistbuddy -c "Add ${path} dict" "$plist"
}

configure_finder_icon_info() {
  local plist="$HOME/Library/Preferences/com.apple.finder.plist"
  local view

  for view in DesktopViewSettings FK_StandardViewSettings StandardViewSettings; do
    ensure_plist_dict "$plist" ":${view}"
    ensure_plist_dict "$plist" ":${view}:IconViewSettings"
    set_plist_value "$plist" ":${view}:IconViewSettings:showItemInfo" bool true
  done

  ensure_plist_dict "$plist" ":DesktopViewSettings"
  ensure_plist_dict "$plist" ":DesktopViewSettings:IconViewSettings"
  set_plist_value "$plist" ":DesktopViewSettings:IconViewSettings:labelOnBottom" bool false
}

# Let regression tests source the helpers without applying host settings.
if [[ "$ZSH_EVAL_CONTEXT" == *":file" ]]; then
  return 0
fi

# System Preferences is not necessarily running, and modern macOS uses System
# Settings. Failing to close the old application is not a defaults failure.
osascript -e 'tell application "System Preferences" to quit' 2>/dev/null || true
echo "Configuring macOS"

sudo -v
while true; do
  sudo -n true
  sleep 60
  kill -0 "$$" || exit
done 2>/dev/null &
sudo_keepalive_pid=$!
trap 'kill "$sudo_keepalive_pid" 2>/dev/null || true' EXIT INT TERM

mkdir -p "$HOME/Pictures/mac-screenshots"

###############################################################################
# General UI/UX                                                               #
###############################################################################

# Disable the sound effects on boot. Apple Silicon uses StartupMute; the
# SystemAudioVolume trick only works on Intel Macs.
if [[ "$(uname -m)" == "arm64" ]]; then
  sudo nvram StartupMute=%01
else
  sudo nvram SystemAudioVolume="%80"
fi

# Increase window resize speed for Cocoa applications
defaults write NSGlobalDomain NSWindowResizeTime -float 0.001

# Move any window by holding Ctrl+Cmd and dragging anywhere in it
# (needed for kitty, which runs with hide_window_decorations)
defaults write NSGlobalDomain NSWindowShouldDragOnGesture -bool true

# Save to disk (not to iCloud) by default
defaults write NSGlobalDomain NSDocumentSaveNewDocumentsToCloud -bool false

# Disable the crash reporter
defaults write com.apple.CrashReporter DialogType -string "none"

# Enable full keyboard access for all controls (e.g. enable Tab in modal dialogs)
defaults write NSGlobalDomain AppleKeyboardUIMode -int 3

###############################################################################
# Trackpad, mouse, keyboard, Bluetooth accessories, and input                 #
###############################################################################

# Disable automatic text replacement
defaults write NSGlobalDomain NSAutomaticCapitalizationEnabled -bool false
defaults write NSGlobalDomain NSAutomaticSpellingCorrectionEnabled -bool false
defaults write NSGlobalDomain NSAutomaticTextReplacementEnabled -bool false
defaults write NSGlobalDomain WebAutomaticSpellingCorrectionEnabled -bool false

# Fast key repeat; disable the press-and-hold accent popup so held keys
# actually repeat
defaults write NSGlobalDomain KeyRepeat -int 1
defaults write NSGlobalDomain InitialKeyRepeat -int 10
defaults write NSGlobalDomain ApplePressAndHoldEnabled -bool false

# Disable automatic substitutions
defaults write NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled -bool false
defaults write NSGlobalDomain NSAutomaticSmartQuotesEnabled -bool false
defaults write NSGlobalDomain NSAutomaticSmartDashesEnabled -bool false
defaults write NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool false
defaults write NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled -bool false

# Use scroll gesture with the Ctrl (^) modifier key to zoom
defaults_write_protected com.apple.universalaccess closeViewScrollWheelToggle -bool true
defaults_write_protected com.apple.universalaccess HIDScrollZoomModifierMask -int 262144

# Follow the keyboard focus while zoomed in
defaults_write_protected com.apple.universalaccess closeViewZoomFollowsFocus -bool true

# Set language and text formats (locale string as System Settings writes it:
# English with region United Kingdom, EUR currency)
defaults write NSGlobalDomain AppleLanguages -array "en"
defaults write NSGlobalDomain AppleLocale -string "en_001@currency=eur;rg=gbzzzz"
defaults write NSGlobalDomain AppleMeasurementUnits -string "Centimeters"
defaults write NSGlobalDomain AppleMetricUnits -bool true

###############################################################################
# Energy saving                                                               #
###############################################################################

# Enable lid wakeup
sudo pmset -a lidwake 1

###############################################################################
# Screen                                                                      #
###############################################################################

# Save screenshots to folder
defaults write com.apple.screencapture location -string "${HOME}/Pictures/mac-screenshots"

# Save screenshots in PNG format (Opts: BMP, GIF, JPG, PDF, TIFF)
defaults write com.apple.screencapture type -string "png"

###############################################################################
# Finder                                                                      #
###############################################################################

# Finder: disable window animations and Get Info animations
defaults write com.apple.finder DisableAllAnimations -bool true

# Show hidden files
defaults write com.apple.finder AppleShowAllFiles -bool true

# New Finder windows open in the home directory
defaults write com.apple.finder NewWindowTarget -string "PfHm"
defaults write com.apple.finder NewWindowTargetPath -string "file://${HOME}/"

# Always open everything in Finder's list view.
# (domain is case-sensitive: com.apple.finder, not com.apple.Finder)
defaults write com.apple.finder FXPreferredViewStyle -string "Nlsv"

# Show all extensions
defaults write NSGlobalDomain AppleShowAllExtensions -bool true

# Display full POSIX path as Finder window title
defaults write com.apple.finder _FXShowPosixPathInTitle -bool true

# Keep folders on top when sorting by name
defaults write com.apple.finder _FXSortFoldersFirst -bool true

# Disable the warning when changing a file extension
defaults write com.apple.finder FXEnableExtensionChangeWarning -bool false

# Show item info near icons on the desktop and in other icon views. The plist
# may not contain these nested dictionaries on a fresh macOS account.
configure_finder_icon_info

# Disable the warning before emptying the Trash
defaults write com.apple.finder WarnOnEmptyTrash -bool false

# Remove items from the Trash automatically after 30 days
defaults write com.apple.finder FXRemoveOldTrashItems -bool true

# Expand the following File Info panes:
# “General”, “Open with”, and “Sharing & Permissions”
defaults write com.apple.finder FXInfoPanesExpanded -dict \
  General -bool true \
  OpenWith -bool true \
  Privileges -bool true

# Show the ~/Library folder.
chflags nohidden ~/Library
# Show the /Volumes folder
sudo chflags nohidden /Volumes

# Show exxternal drives, network drives, removable media, and mounted servers on the desktop
defaults write com.apple.finder ShowExternalHardDrivesOnDesktop -bool true
defaults write com.apple.finder ShowHardDrivesOnDesktop -bool true
defaults write com.apple.finder ShowMountedServersOnDesktop -bool true
defaults write com.apple.finder ShowRemovableMediaOnDesktop -bool true

# Show the status bar
defaults write com.apple.finder ShowStatusBar -bool true

# Show the path bar
defaults write com.apple.finder ShowPathbar -bool true

# Avoid creating .DS_Store files on network or USB volumes
defaults write com.apple.desktopservices DSDontWriteNetworkStores -bool true
defaults write com.apple.desktopservices DSDontWriteUSBStores -bool true

# Auto-opening mounted volumes (auto-open-ro-root / auto-open-rw-root /
# OpenWindowForNewRemovableDisk) is deliberately NOT enabled: automatically
# opening removable media is a classic malicious-USB vector.

# Default search path to whole system & system files
defaults write com.apple.finder FXDefaultSearchScope -string "SCev"

# Enable closing finder
defaults write com.apple.finder QuitMenuItem -bool true

###############################################################################
# Dock, Dashboard, and hot corners                                            #
###############################################################################

# Icon size and magnification
defaults write com.apple.dock largesize -int 71
defaults write com.apple.dock tilesize -int 34
defaults write com.apple.dock magnification -bool true

# Auto-hide the Dock with no reveal delay
defaults write com.apple.dock autohide -bool true
defaults write com.apple.dock autohide-delay -float 0

# Minimize windows into their application’s icon
defaults write com.apple.dock minimize-to-application -bool true

# Don’t automatically rearrange Spaces based on most recent use
defaults write com.apple.dock mru-spaces -bool false

# Don’t show recent applications in Dock
defaults write com.apple.dock show-recents -bool false

# Hide Siri from the menu bar
defaults write com.apple.Siri StatusMenuVisible -bool false

###############################################################################
# TextEdit, and Disk Utility                                                  #
###############################################################################

# Use plain text mode for new TextEdit documents
defaults write com.apple.TextEdit RichText -int 0
# Open and save files as UTF-8 in TextEdit
defaults write com.apple.TextEdit PlainTextEncoding -int 4
defaults write com.apple.TextEdit PlainTextEncodingForWrite -int 4
# Set tab width to 4 spaces
defaults write com.apple.TextEdit TabWidth -int 4

# Enable the debug menu in Disk Utility
defaults write com.apple.DiskUtility DUDebugMenuEnabled -bool true
defaults write com.apple.DiskUtility advanced-image-options -bool true

###############################################################################
# Mac App Store                                                               #
###############################################################################

# Software update policy (automatic checks/downloads, critical updates, app
# auto-update) is owned by harden.zsh, which writes the effective system-level
# /Library/Preferences keys. Apply it with: ./bootstrap.sh --harden

###############################################################################
# Terminal & iTerm 2                                                          #
###############################################################################

# Only use UTF-8 in Terminal.app
defaults write com.apple.terminal StringEncodings -array 4

# Disable line marks
defaults write com.apple.terminal ShowLineMarks -int 0

# Enable “focus follows mouse” for Terminal.app and all X11 apps
defaults write com.apple.terminal FocusFollowsMouse -bool true
defaults write org.x.X11 wm_ffm -bool true

# Enable Secure Keyboard Entry in Terminal.app (blocks other processes from
# reading keystrokes typed into it)
# See: https://security.stackexchange.com/a/47786/8918
defaults write com.apple.terminal SecureKeyboardEntry -bool true

###############################################################################
# TouchID for sudo                                                            #
###############################################################################

# sudo_local.template was introduced in macOS 14.  Do not replace an existing
# local PAM policy: users commonly add pam_reattach or other required modules.
# Instead, preserve the file and append exactly the Touch ID entry when absent.
touchid_sudo_local="/etc/pam.d/sudo_local"
touchid_template="/etc/pam.d/sudo_local.template"
touchid_macos_major="$(/usr/bin/sw_vers -productVersion | /usr/bin/cut -d. -f1)"

if (( touchid_macos_major < 14 )); then
  echo "Skipping Touch ID sudo setup: macOS 14 or newer is required"
elif [[ ! -f "$touchid_template" ]]; then
  echo "Skipping Touch ID sudo setup: $touchid_template is unavailable"
elif /usr/bin/sudo /usr/bin/grep -Eq '^[[:space:]]*auth[[:space:]]+sufficient[[:space:]]+pam_tid\.so([[:space:]]|$)' "$touchid_sudo_local" 2>/dev/null; then
  echo "Touch ID sudo setup already present"
else
  if [[ -f "$touchid_sudo_local" ]]; then
    touchid_backup="${touchid_sudo_local}.dotfiles-backup.$(/bin/date +%Y%m%d_%H%M%S)"
    /usr/bin/sudo /bin/cp -p "$touchid_sudo_local" "$touchid_backup" || exit 1
    echo "Backed up existing sudo_local policy to $touchid_backup"
  else
    /usr/bin/sudo /bin/cp "$touchid_template" "$touchid_sudo_local" || exit 1
  fi

  echo 'auth       sufficient     pam_tid.so' | /usr/bin/sudo /usr/bin/tee -a "$touchid_sudo_local" >/dev/null || exit 1
  echo "Enabled Touch ID for sudo"
fi

###############################################################################
# Time Machine                                                                #
###############################################################################
# Prevent Time Machine from prompting to use new hard drives as backup volume
defaults write com.apple.TimeMachine DoNotOfferNewDisksForBackup -bool true

###############################################################################
# Safari                                                                      #
###############################################################################
# Don’t send search queries to Apple
defaults_write_protected com.apple.Safari UniversalSearchEnabled -bool false
defaults_write_protected com.apple.Safari SuppressSearchSuggestions -bool true

# Enable the Develop menu and the Web Inspector in Safari
defaults_write_protected com.apple.Safari IncludeDevelopMenu -bool true
defaults_write_protected com.apple.Safari WebKitDeveloperExtrasEnabledPreferenceKey -bool true
defaults_write_protected com.apple.Safari com.apple.Safari.ContentPageGroupIdentifier.WebKit2DeveloperExtrasEnabled -bool true

defaults_write_protected com.apple.Safari AutoOpenSafeDownloads -bool false

###############################################################################
# Activity Monitor                                                            #
###############################################################################

# Show the main window when launching Activity Monitor
defaults write com.apple.ActivityMonitor OpenMainWindow -bool true

# Visualize CPU usage in the Activity Monitor Dock icon
defaults write com.apple.ActivityMonitor IconType -int 5

# Show all processes in Activity Monitor (valid codes are 100-107; 100 = All)
defaults write com.apple.ActivityMonitor ShowCategory -int 100

# Sort Activity Monitor results by CPU usage
defaults write com.apple.ActivityMonitor SortColumn -string "CPUUsage"
defaults write com.apple.ActivityMonitor SortDirection -int 0

# Expanded Save and Print dialogs by default.
defaults write NSGlobalDomain NSNavPanelExpandedStateForSaveMode -bool true
defaults write NSGlobalDomain PMPrintingExpandedStateForPrint -bool true
defaults write NSGlobalDomain PMPrintingExpandedStateForPrint2 -bool true
###############################################################################
# Harden                                                                      #
###############################################################################
# source ./harden.zsh
###############################################################################
# Kill affected applications                                                  #
###############################################################################

# Only the applications this script actually configures.
for app in "Activity Monitor" \
  "cfprefsd" \
  "Disk Utility" \
  "Dock" \
  "Finder" \
  "Safari" \
  "SystemUIServer" \
  "Terminal" \
  "TextEdit"; do
  # Most applications are not running during provisioning.
  killall "${app}" &>/dev/null || true
done

echo "Done. Note that some of these changes require a logout/restart to take effect."
