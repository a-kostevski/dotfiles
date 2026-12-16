# Interactive functions. bash has no autoload; the zsh functions/ directory
# is ported here as plain definitions.

# cd: list the directory after changing into it (zsh functions/cd)
cd() {
   builtin cd "$@" || return 1
   if command -v eza &>/dev/null; then
      eza -al --group-directories-first --no-permissions --no-filesize --no-time --no-user --icons
   fi
}

# mans: fuzzy-search man pages (zsh functions/mans)
mans() {
   command_exists fzf || { echo "mans: fzf not installed" >&2; return 1; }
   man -k . \
    | fzf -n1,2 --preview "echo {} \
    | cut -d' ' -f1 \
    | sed 's# (#.#' \
    | sed 's#)##' \
    | xargs -I% man %" --bind "enter:execute: \
      (echo {} \
      | cut -d' ' -f1 \
      | sed 's# (#.#' \
      | sed 's#)##' \
      | xargs -I% man % \
      | less -R)"
}
