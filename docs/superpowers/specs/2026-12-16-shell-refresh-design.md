# Shell refresh — prune, smarter cd, atuin, tmux

Date: 2026-12-16

## Goal

Remove shell config that is never used, and improve directory jumping,
history search and tmux. Prompt, vi mode, fzf file picker and the zsh plugin
setup stay as they are.

## Decisions

| Topic | Decision |
|---|---|
| Evidence | Distinct commands in this Mac's zsh history since 2026-07-11; servers not measured |
| `thefuck`, `colordiff` | Removed |
| `diff` | Wrapper around real `diff`, piped through delta |
| `cd` | zoxide takes over `cd` in zsh; `z` kept as an alias |
| Ctrl-R | atuin in zsh on macOS; fzf everywhere else |
| atuin sync | Off |
| tmux plugins | None, and no plugin manager |
| tmux prefix | Unchanged (Ctrl-B) |
| Homebrew uninstalls | Not done by this change; ask first |

Out of scope: `pyenv` packages and other package drift, Starship, bash
versions of the zoxide `cd` and atuin.

## 1. Prune (zsh and bash)

### Remove

- `thefuck`: `71-plugins.zsh`, `71-tools.bash`, `packages.conf`, `README.md`,
  and `install_thefuck` plus its only helper `uv_command` in
  `install/install-ubuntu.sh`.
- `colordiff`: both alias files and `packages.conf`.
- Aliases, in both shells where present:
  - General: `zets`, `desk`, `conf`, `gorepo`, `hidedesktop`, `showdesktop`,
    `clippaste`
  - Docker: `dsr`, `dsp`, `drun`, `drmid`, `drmc`, `dpsa`, `dnames`, `dl`,
    `dip`, `dim`, `di`, `dex`, `dcr`
- The `src` function (`config/zsh/functions/src`, `70-functions.bash`).
- `lib/docker.zsh` and `lib/docker.bash`, including the unused `dlab`.
- The commented-out pyenv block in `71-plugins.zsh`.
- The viins `^R` binding in `50-keybindings.zsh`; fzf already overrides it.

### Keep

- `clip`, `localip4`, `publicip4`: other aliases call them.
- `dc`, `dcu`, `dcd`, `dcl`, `dcre`, `dps`. `dc` becomes
  `docker compose` and `dcl` becomes `docker compose logs`, as plain aliases.

### `diff`

- Output to a terminal with delta installed: `command diff -u "$@" | delta`,
  returning the exit status of `diff`, not delta.
- Otherwise: plain `command diff "$@"`, so pipes and redirects get unchanged
  output.
- Without delta, a terminal gets `diff --color=auto`.
- Output-style flags (`-y`, `-c`, `-e`, `-q`, `-n`, `-D` and their long forms)
  also get plain `diff --color=auto`: `diff` rejects two styles at once, and
  delta drops lines from non-unified output.

## 2. Smarter `cd` (zsh)

- `zoxide init zsh --cmd cd`, still the last thing in `71-plugins.zsh`.
- Order: an existing path wins; otherwise zoxide's best match. `cdi` opens
  the interactive picker.
- `alias z=cd` keeps the old habit working.
- Accepted change: a mistyped `cd` can jump to a fuzzy match instead of
  failing.
- Interactive shells only, so scripts keep the builtin. Claude Code's shell
  snapshot currently holds no functions, so it keeps the builtin too;
  re-check this during verification.

## 3. Atuin (zsh, macOS)

- `packages.conf`: `atuin` in the standard tier, brew only.
- New `config/atuin/config.toml`, linked by a new `[standard]` manifest entry
  to `{XDG_CONFIG}/atuin`:

| Setting | Value | Why |
|---|---|---|
| `auto_sync` | `false` | Local only |
| `update_check` | `false` | Homebrew handles updates |
| `keymap_mode` | `"auto"` | Follows vi insert/normal mode |
| `enter_accept` | `false` | Enter puts the command on the line to edit, like fzf today |

- `zshenv` sets `ATUIN_CONFIG_DIR` and `ATUIN_HOME` to the XDG directories.
  Otherwise atuin uses `~/.atuin` and ignores the linked config.
- `ATUIN_NOBIND=true atuin init zsh`, then bind Ctrl-R by hand after fzf. Up,
  Ctrl-T and vi-mode `/` stay as they are. If atuin is missing, fzf's Ctrl-R
  stays.
- Cache the init script under `$XDG_CACHE_HOME/zsh`, named after the resolved
  binary path so an upgrade gets a new one.
- Load it before zsh-autosuggestions, which then resets
  `ZSH_AUTOSUGGEST_STRATEGY` to `(history completion)`. Atuin adds itself to
  it, which would start a process while typing.
- zsh keeps writing its own history file.
- One-time setup per machine, documented in the README and run by the user:
  `brew install atuin`, then `atuin import zsh`.

## 4. tmux

Must work on tmux 3.2a and later, so no `allow-passthrough`.

### `config/tmux/tmux.conf`

- Theme: new `config/tmux/tokyonight_moon.conf`, adapted from tokyonight.nvim's
  tmux extra, with a 24-hour clock and a prefix indicator built on
  `client_prefix` instead of the prefix-highlight plugin.
- Splits and new windows open in the current pane's directory. `|` and `-`
  are added next to the default split keys.
- Copy mode: `v` starts a selection, `y` copies. `set-clipboard on` sends the
  text to the terminal with OSC 52, which also works over SSH.
- Windows and panes number from 1.

### Alt-h/j/k/l

kitty uses these keys to switch its own windows, so tmux never sees them.

1. tmux: a `client-session-changed` hook writes the kitty user variable
   `IS_TMUX=1` to `#{client_tty}`. (`client-attached` does not fire for
   `new-session`.)
2. kitty: pass Alt-h/j/k/l through when the focused window has `IS_TMUX`, the
   same way it does for `IS_NVIM`.
3. tmux: root bindings move between panes, or forward the key when
   `@pane-is-vim` is set.
4. Neovim: add `smart-splits-nvim/backend-tmux`, with backends in priority
   order tmux, then kitty.
5. zsh: outside tmux and inside kitty, a `precmd` hook clears `IS_TMUX`. This
   covers detaching and dropped SSH sessions.

Limits:

- At the outer edge of tmux, the keys do not continue into kitty windows; use
  kitty's Cmd-Shift-arrows.
- Only right Option sends Alt (`macos_option_as_alt right`).

## Delivery

Branch `feat/shell-refresh`, one commit per section.

## Verification

| Check | Pass |
|---|---|
| `make .lint-shell`, `zsh -n`, `bash -n` | Clean |
| `stylua --check config/nvim`, `luac -p` on changed files | Clean |
| Leftover references to removed names | None outside `docs/` |
| zsh warm startup, 10 runs before and after | At most 15 ms slower |
| `diff`: changed files, same files, `-r`, `-q`, `-y`, piped | Correct output and exit status |
| `cd`: real path, `-`, no argument, fuzzy match, no match | Correct directory or error |
| Key bindings | Ctrl-R is atuin; Ctrl-T is fzf; Up is prefix search |
| With atuin hidden from PATH | Ctrl-R is fzf; no startup errors |
| tmux on a throwaway server | Config loads without errors; splits, copy and theme work |
| Neovim in tmux, sandboxed data dir | Alt-h/j/k/l crosses between Neovim and tmux panes |
| `dotfiles status`, bootstrap `--dry-run` | No broken or missing links after sync |

The kitty pass-through and the clipboard over SSH need a real kitty window,
so the user checks those by hand.
