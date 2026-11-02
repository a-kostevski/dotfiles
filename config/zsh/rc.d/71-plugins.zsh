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

## thefuck - lazy load as it's not needed immediately
if command_exists thefuck; then
  _lazy_load_cmd fuck 'eval "$(thefuck --alias)"'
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
    op completion zsh > "$op_cache" 2>/dev/null || : > "$op_cache"
  fi
  if [[ -s "$op_cache" ]]; then
    source "$op_cache"
    compdef _op op
  fi
  export OP_BIOMETRIC_UNLOCK_ENABLED=1

  # Shell plugin aliases written by `op plugin init` (e.g. gh via op)
  if [[ -f "$XDG_CONFIG_HOME/op/plugins.sh" ]]; then
    source "$XDG_CONFIG_HOME/op/plugins.sh"
  fi

  # Declared op shell plugins: wrap installed tools so credentials come from
  # 1Password (`op plugin init <name>` once per machine binds the item;
  # unconfigured plugins pass commands through untouched)
  local -a op_plugins=(gh cargo)
  local op_plugin
  for op_plugin in $op_plugins; do
    command_exists "$op_plugin" && alias "$op_plugin"="op plugin run -- $op_plugin"
  done

  # Set SSH_AUTH_SOCK for 1Password SSH agent (macOS only)
  local op_sock="$(op_ssh_agent_sock)"
  if [[ -S "$op_sock" ]]; then
    export SSH_AUTH_SOCK="$op_sock"
  fi
fi

## pyenv
# if command -v pyenv >/dev/null 2>&1; then
#   export PYENV_ROOT=$XDG_DATA_HOME/pyenv
#   eval "$(pyenv init -)"
#   [[ -z "${PYENV_VIRTUALENV_INIT}" ]] && eval "$(pyenv virtualenv-init -)"
# fi

## uv and uvx completions - lazy load
if command_exists uv; then
  _lazy_load_cmd uv 'eval "$(uv generate-shell-completion zsh)"'
fi

if command_exists uvx; then
  _lazy_load_cmd uvx 'eval "$(uvx --generate-shell-completion zsh)"'
fi

## zsh-defer - loads synchronously; subsequent _plug_load calls defer
_plug_load "romkatv/zsh-defer"

## zsh-completions - clone only; 30-completions.zsh adds it to fpath before compinit
_plug_clone "zsh-users/zsh-completions"

## zsh-autosuggestions
export ZSH_AUTOSUGGEST_STRATEGY=(history completion)
export ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=20
_plug_load "zsh-users/zsh-autosuggestions"

## zsh-syntax-highlighting - must load after autosuggestions (it wraps
## existing ZLE widgets and misses ones defined later)
export ZSH_HIGHLIGHT_MAXLENGTH=200
export ZSH_HIGHLIGHT_HIGHLIGHTERS=(main brackets pattern cursor)
_plug_load "zsh-users/zsh-syntax-highlighting"


if command_exists zoxide; then
  export _ZO_DATA_DIR=$XDG_DATA_HOME/zoxide
  eval "$(zoxide init zsh)"
fi
