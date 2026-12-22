## Lazy loading helper for commands
_lazy_load_cmd() {
  local cmd="$1"
  local init_cmd="$2"

  eval "$cmd() {
    unfunction $cmd
    $init_cmd
    $cmd \"\$@\"
  }"
}

## fzf - load immediately as it's frequently used
if command_exists fzf; then
  # Layout and colors live in config/fzf/fzfrc
  if [[ -r "$XDG_CONFIG_HOME/fzf/fzfrc" ]]; then
    export FZF_DEFAULT_OPTS_FILE="$XDG_CONFIG_HOME/fzf/fzfrc"
  fi
  # fd honours .gitignore (build output, venvs); fzf's built-in walker doesn't
  if command_exists fd; then
    export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
    export FZF_CTRL_T_COMMAND='fd --hidden --follow --exclude .git'
    export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
    # Used by ** completion
    _fzf_compgen_path() { fd --hidden --follow --exclude .git . "$1" }
    _fzf_compgen_dir() { fd --type d --hidden --follow --exclude .git . "$1" }
  fi
  if command_exists fzf-preview; then
    export FZF_CTRL_T_OPTS="--preview 'fzf-preview {}'"
    export FZF_ALT_C_OPTS="--preview 'fzf-preview {}'"
  fi

  # Cache the init script for faster startup (mirrors op_completion caching)
  local fzf_cache="$XDG_CACHE_HOME/zsh/fzf_init"
  local fzf_bin="$(command -v fzf)"
  if [[ ! -f "$fzf_cache" ]] || [[ "$fzf_bin" -nt "$fzf_cache" ]]; then
    mkdir -p "${fzf_cache:h}"
    fzf --zsh > "$fzf_cache" 2>/dev/null || : > "$fzf_cache"
  fi
  if [[ -s "$fzf_cache" ]]; then
    source "$fzf_cache"
  elif [[ -f ~/.fzf.zsh ]]; then
    source ~/.fzf.zsh
  fi
fi

## atuin - takes Ctrl-R from fzf above; without atuin, fzf keeps it. Must come
## before zsh-autosuggestions below, which resets the strategy atuin changes.
if command_exists atuin; then
  local atuin_bin="$(command -v atuin)"
  # The resolved path holds the version, so an upgrade gets a fresh cache
  local atuin_cache="$XDG_CACHE_HOME/zsh/atuin_init${${atuin_bin:A}//\//_}"
  if [[ ! -s "$atuin_cache" ]]; then
    mkdir -p "${atuin_cache:h}"
    # NOBIND: atuin would also take Up and vi-mode /
    ATUIN_NOBIND=true atuin init zsh > "$atuin_cache" 2>/dev/null || rm -f "$atuin_cache"
  fi
  if [[ -s "$atuin_cache" ]]; then
    source "$atuin_cache"
    bindkey -M viins '^R' atuin-search-viins
    bindkey -M vicmd '^R' atuin-search-vicmd
  fi
fi

## direnv - cannot lazy load; the precmd hook must be active before the
## first prompt in a directory with an .envrc
if command_exists direnv; then
  eval "$(direnv hook zsh)"
fi

if test -n "$KITTY_INSTALLATION_DIR"; then
  export KITTY_SHELL_INTEGRATION="enabled"
  autoload -Uz -- "$KITTY_INSTALLATION_DIR"/shell-integration/zsh/kitty-integration
  kitty-integration
  unfunction kitty-integration
fi

## 1password - load immediately as it's security-critical
if command_exists op; then
  # Cache completion script for faster startup (mirrors brew_shellenv caching)
  local op_cache="$XDG_CACHE_HOME/zsh/op_completion"
  local op_bin="$(command -v op)"
  if [[ ! -f "$op_cache" ]] || [[ "$op_bin" -nt "$op_cache" ]]; then
    mkdir -p "${op_cache:h}"
    # No cache on failure: an empty file newer than op would disable
    # completion until the next op update; the next shell retries instead.
    op completion zsh > "$op_cache" 2>/dev/null || rm -f "$op_cache"
  fi
  if [[ -s "$op_cache" ]]; then
    source "$op_cache"
    compdef _op op
  fi
  export OP_BIOMETRIC_UNLOCK_ENABLED=1

  # Shell plugin aliases (gh, cargo, ...) written by `op plugin init <tool>`,
  # run once per machine. Only initialized plugins get an alias: `op plugin
  # run` on an unconfigured plugin opens a 1Password item picker.
  if [[ -f "$XDG_CONFIG_HOME/op/plugins.sh" ]]; then
    source "$XDG_CONFIG_HOME/op/plugins.sh"
  fi

  # Set SSH_AUTH_SOCK for 1Password SSH agent (macOS only)
  local op_sock="$(op_ssh_agent_sock)"
  if [[ -S "$op_sock" ]]; then
    export SSH_AUTH_SOCK="$op_sock"
  fi
fi

## docker - Docker Desktop doesn't put its completion on fpath
if command_exists docker && (( ! $+_comps[docker] )); then
  local docker_cache="$XDG_CACHE_HOME/zsh/docker_completion"
  local docker_bin="$(command -v docker)"
  if [[ ! -s "$docker_cache" ]] || [[ "$docker_bin" -nt "$docker_cache" ]]; then
    mkdir -p "${docker_cache:h}"
    docker completion zsh > "$docker_cache" 2>/dev/null || rm -f "$docker_cache"
  fi
  [[ -s "$docker_cache" ]] && source "$docker_cache"
fi

## uv and uvx completions - Homebrew installs them; lazy load elsewhere
if command_exists uv && (( ! $+_comps[uv] )); then
  _lazy_load_cmd uv 'eval "$(uv generate-shell-completion zsh)"'
fi

if command_exists uvx && (( ! $+_comps[uvx] )); then
  _lazy_load_cmd uvx 'eval "$(uvx --generate-shell-completion zsh)"'
fi

## zsh-defer - loads synchronously; subsequent _plug_load calls defer
_plug_load "romkatv/zsh-defer"

## zsh-completions - clone only; 30-completions.zsh adds it to fpath before compinit
_plug_clone "zsh-users/zsh-completions"

## zsh-autosuggestions
export ZSH_AUTOSUGGEST_STRATEGY=(history completion)
export ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=20
# The plugin's defaults, plus the vi operators: once wrapped they obey
# KEYTIMEOUT, which breaks cs/ds/ys (50-keybindings.zsh) at typing speed
typeset -ga ZSH_AUTOSUGGEST_IGNORE_WIDGETS=(
  orig-\* beep run-help set-local-history which-command yank yank-pop zle-\*
  vi-change vi-delete vi-yank
)
_plug_load "zsh-users/zsh-autosuggestions"

## zsh-syntax-highlighting - must load after autosuggestions (it wraps
## existing ZLE widgets and misses ones defined later)
export ZSH_HIGHLIGHT_MAXLENGTH=200
export ZSH_HIGHLIGHT_HIGHLIGHTERS=(main brackets pattern cursor)
_plug_load "zsh-users/zsh-syntax-highlighting"

## zoxide - cd goes to a path if it exists, else to the best match; cdi picks
## interactively. Keep last: zoxide warns if its hook gets overwritten.
if command_exists zoxide; then
  export _ZO_DATA_DIR=$XDG_DATA_HOME/zoxide
  eval "$(zoxide init zsh --cmd cd)"
  alias z=cd
fi
