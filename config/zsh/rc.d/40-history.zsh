setopt append_history            # Append history to the history file.
setopt extended_history          # Record timestamp and duration of each command.
setopt hist_ignore_dups          # Do not record an event that was just recorded again.
setopt hist_ignore_all_dups      # Delete an old recorded event if a new event is a duplicate.
setopt hist_find_no_dups         # Do not display a previously found event.
setopt hist_ignore_space         # Do not record an event starting with a space.
setopt hist_save_no_dups         # Do not write a duplicate event to the history file.
setopt hist_reduce_blanks        # Remove superfluous blanks before recording.
setopt hist_verify               # Do not execute immediately upon history expansion.
setopt share_history             # Share history between all sessions.

# zsh does not create HISTFILE's parent directory
[[ -d "${XDG_STATE_HOME:-$HOME/.local/state}/zsh" ]] || command mkdir -p -m 0700 "${XDG_STATE_HOME:-$HOME/.local/state}/zsh"
# Not exported (+x also undoes an inherited export): a child bash would
# otherwise write to zsh's history file
typeset +x HISTFILE=$XDG_STATE_HOME/zsh/zhistory
typeset +x HISTSIZE=110000
typeset +x SAVEHIST=100000
HISTORY_IGNORE="(ll|ls|cd|cd -|pwd|exit|date)"
