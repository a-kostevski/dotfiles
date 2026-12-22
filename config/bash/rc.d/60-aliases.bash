# Aliases. Mirrors zsh/rc.d/60-aliases.zsh.

# --- Navigation ---
alias ..="cd .."
alias ...="cd ../.."
alias ....="cd ../../.."
alias .....="cd ../../../.."

alias dev="cd ~/dev"
alias dot='cd "$DOTDIR"'
alias proj="cd ~/dev/projects"
alias life="cd ~/life"
alias inbox="cd ~/life/0-inbox/"
alias config='cd "$XDG_CONFIG_HOME"'
alias repos="cd ~/dev/repos"
alias yrepo="cd ~/dev/repos/ymsen.com"
alias yrepos="cd ~/dev/repos/ymsen.com"
alias ghrepo="cd ~/dev/repos/github.com/a-kostevski"
clconfig() { cd "$HOME/Library/Application Support/Claude/" || return; }
alias c="clear"
alias clr="clear"

# --- Network ---
# shellcheck disable=SC2142  # \$2 etc. are awk fields, not shell positionals
if is_macos; then
    alias getmac="ifconfig en0 | grep 'ether' | awk '{print \$2}'"
    alias localip4="ipconfig getifaddr en0"
    alias localip6="ifconfig en0 | grep inet6 | awk '{print \$2}'"
    alias routerip="ipconfig getoption en0 router"
else
    # Linux equivalents - note: interface name may vary
    alias getmac="ip link show | grep 'link/ether' | head -1 | awk '{print \$2}'"
    alias localip4="hostname -I | awk '{print \$1}'"
    alias localip6="ip -6 addr show scope global | grep inet6 | head -1 | awk '{print \$2}' | cut -d'/' -f1"
    alias routerip="ip route | grep default | awk '{print \$3}'"
fi

alias geoip="curl https://ipinfo.io/"
alias localip="localip4"
alias publicip4="curl https://ipinfo.io/ip"
alias publicip="publicip4"
alias openports="lsof -i -P -n | grep LISTEN"

alias urlencode="python3 -c 'import sys, urllib.parse as parse; print(parse.quote_plus(sys.argv[1]));'"
alias urldecode="python3 -c 'import sys, urllib.parse as parse; print(parse.unquote(sys.argv[1]));'"

# --- Config editing ---
alias dotconfig='cd "$DOTDIR" && $EDITOR .'
alias zshconfig='cd "$DOTDIR/config/zsh" && $EDITOR .'
alias bashconfig='cd "$DOTDIR/config/bash" && $EDITOR .'
alias nvimconfig='cd "$DOTDIR/config/nvim" && $EDITOR .'

# --- Macos bins ---
if is_macos; then
    alias plistbuddy="/usr/libexec/PlistBuddy"
    alias lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
fi

# --- Command defaults ---
# diff: page through delta in a terminal, plain output in pipes. delta only
# reads unified diffs (it drops lines from other styles), so those skip it.
diff() {
  if [[ ! -t 1 ]]; then
    command diff "$@"
    return
  fi
  local arg pager=delta
  command_exists delta || pager=
  for arg in "$@"; do
    case "$arg" in
      --) break ;;
      --side-by-side | --context* | --ed | --brief | --normal | --rcs | --ifdef*) pager= ;;
      --*) ;;
      -*[ycCeqnD]*) pager= ;;
    esac
  done
  if [[ -z "$pager" ]]; then
    command diff --color=auto "$@"
    return
  fi
  command diff -u "$@" | delta
  return "${PIPESTATUS[0]}"
}
alias grep='grep --color=auto'
command_exists bat && alias cat="bat"

alias map="xargs -n1"
alias vi="nvim"
alias vim="nvim"
command_exists zotify && alias zotify='zotify --config-location "${XDG_CONFIG_HOME:-$HOME}/zotify/zconfig.json"'

# --- ls ---
# ls shows hidden files, one per line; columns when the list is taller than the screen
_ls_auto() {
    if [[ -t 1 ]]; then
        local rows
        rows=$(_ls_cmd -1 "$@" 2>/dev/null | wc -l)
        (( rows <= ${LINES:-24} - 2 )) && set -- -1 "$@"
    fi
    _ls_cmd "$@"
}
alias ls="_ls_auto"
if command_exists eza; then
    _ls_cmd() { command eza -a --icons --group-directories-first "$@"; }
    alias la="eza -a --git --icons --group-directories-first"
    alias ll="eza -ahlF --git --icons --group-directories-first"
    alias lt="eza --tree --level=2 --group-directories-first"
else
    _ls_cmd() { command ls -A "$@"; }
    alias la="command ls -A"
    alias ll="command ls -ahlF"
fi

# --- Docker ---
alias dc="docker compose"
alias dcu="docker compose up -d"
alias dcd="docker compose down"
alias dcl="docker compose logs"
dcre() { docker compose down "${@}" && docker compose up -d "${@}" && docker compose logs -f "${@}"; }
alias dps="docker ps"

# Note: no manpath entry here — it would shadow manpath(1); no fpath in bash
alias path='echo "$PATH" | tr ":" "\n"'
alias infopath='echo "$INFOPATH" | tr ":" "\n"'

# --- Utils ---
# Cross-platform clipboard copy
if is_macos; then
    alias clip='pbcopy'
elif command_exists xclip; then
    alias clip='xclip -selection clipboard'
elif command_exists wl-copy; then
    alias clip='wl-copy'
fi

if alias clip &>/dev/null; then
    alias cpwd='pwd | tr -d "\n" | clip'
    alias newpasswd="LC_ALL=C tr -dc '[:alnum:][:punct:]' < /dev/urandom | head -c 25 | clip && echo \"Password copied to clipboard\""
fi

# Cross-platform open command
if is_macos; then
    # open is native on macOS
    :
elif command_exists xdg-open; then
    alias open='xdg-open'
fi

# macOS-specific utilities
if is_macos; then
    finder() {
        local dir
        dir="$(osascript -e 'tell application "Finder" to POSIX path of (target of window 1 as alias)')" && cd "$dir" || return
    }
fi

# Homebrew-specific (available on both macOS and Linux if installed)
if command_exists brew; then
    alias brgraph='brew graph --installed --highlight-leaves | fdp -T png -o "${TMPDIR:-/tmp}/brewgraph.png" && open "${TMPDIR:-/tmp}/brewgraph.png"'
    alias brup="brew update && brew upgrade"
fi

# PDF merge (requires ghostscript)
if command_exists gs; then
    alias mergepdf="gs -q -dNOPAUSE -dBATCH -sDEVICE=pdfwrite -sOutputFile=_merged.pdf"
fi

# Login shell with the env guard cleared, so env and PATH are rebuilt too
alias reload='exec env -u _BASH_ENV_SOURCED bash -l'

# --- Profiling ---
alias bashtime='for i in {1..10}; do time bash -i -c exit; done'
