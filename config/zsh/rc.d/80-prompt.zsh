autoload -Uz vcs_info add-zsh-hook
zmodload zsh/datetime

# Configure vcs_info
zstyle ':vcs_info:*' enable git
# %u/%c only render when check-for-changes is on
zstyle ':vcs_info:*' check-for-changes true
zstyle ':vcs_info:*' formats ' %F{red}λ%f:%b%u%c'
zstyle ':vcs_info:*' actionformats ' %F{red}λ%f:%b|%a%u%c'
zstyle ':vcs_info:*' unstagedstr ' %F{blue}*%f'
zstyle ':vcs_info:*' stagedstr ' %F{green}+%f'

# Add vcs_info to precmd hooks instead of overwriting precmd
add-zsh-hook precmd vcs_info

# --- Last command duration (wall clock; shown when >= 3s) ---
typeset -g _prompt_cmd_start='' _prompt_elapsed=''

_prompt_timer_start() { _prompt_cmd_start=$EPOCHREALTIME }

_prompt_timer_stop() {
  local -i secs
  _prompt_elapsed=''
  # Empty command lines skip preexec, so there is nothing to report
  [[ -n $_prompt_cmd_start ]] || return 0
  (( secs = EPOCHREALTIME - _prompt_cmd_start ))
  _prompt_cmd_start=''
  (( secs >= 3 )) || return 0
  if (( secs >= 3600 )); then
    _prompt_elapsed="$(( secs / 3600 ))h$(( secs % 3600 / 60 ))m"
  elif (( secs >= 60 )); then
    _prompt_elapsed="$(( secs / 60 ))m$(( secs % 60 ))s"
  else
    _prompt_elapsed="${secs}s"
  fi
  _prompt_elapsed=" %F{yellow}took ${_prompt_elapsed}%f"
}

add-zsh-hook preexec _prompt_timer_start
add-zsh-hook precmd _prompt_timer_stop

# Line 1: [user@host] path [took Ns]
# Line 2: exit code (only on failure), then > (red on failure)
PROMPT=$'%F{cyan}[%n@%m]%f %F{white}%~%f${_prompt_elapsed}\n %(?..%F{red}%?%f )%B%(?.%F{blue}.%F{red})>%f%b '
RPROMPT='${vcs_info_msg_0_}'
