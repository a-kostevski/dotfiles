# https://github.com/holman/dotfiles/blob/master/zsh/window.zsh
# title <short> <long>: both are printed literally. Never pass them through
# print -P: with prompt_subst it would execute any $(...) in the command text.
function title() {
    # make nonprintables visible
    local a=${(V)1} b=${(V)2}
    (( $#a > 40 )) && a="${a[1,37]}..."

    case $TERM in
    screen* | tmux*)
        print -rn -- $'\ek'"$a"$'\e\\' # screen/tmux window title (in ^A")
        ;;
    xterm* | rxvt)
        print -rn -- $'\e]2;'"$b"$'\a' # plain xterm title
        ;;
    esac
}

# Kitty's shell integration manages titles itself; only hook these elsewhere
if [[ -z "$KITTY_INSTALLATION_DIR" ]]; then
    autoload -Uz add-zsh-hook
    _title_precmd() { title "zsh" "${(%):-%m: %~}" }
    _title_preexec() { title "$1" "${(%):-%m}: $1" }
    add-zsh-hook precmd _title_precmd
    add-zsh-hook preexec _title_preexec
fi

# tmux sets IS_TMUX on the kitty window so kitty passes it Alt-h/j/k/l
# (tmux.conf). A prompt outside tmux means tmux is gone, even after a dropped
# SSH session, so give the keys back to kitty.
if [[ -z "$TMUX" && ( -n "$KITTY_WINDOW_ID" || "$TERM" == xterm-kitty ) ]]; then
    autoload -Uz add-zsh-hook
    _tmux_var_clear() { print -n '\e]1337;SetUserVar=IS_TMUX\a' }
    add-zsh-hook precmd _tmux_var_clear
fi
