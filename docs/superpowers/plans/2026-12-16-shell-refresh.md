# Shell Refresh Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove unused shell config and improve `cd`, history search and tmux.

**Architecture:** Edits to existing zsh, bash, tmux, kitty and Neovim config, plus two new files (`config/atuin/config.toml`, `config/tmux/tokyonight_moon.conf`). Every new tool falls back to current behaviour when it is missing.

**Tech Stack:** zsh 5.9, bash 4+, tmux, kitty 0.51, zoxide 0.11, atuin, smart-splits.nvim v3.

**Spec:** `docs/superpowers/specs/2026-12-16-shell-refresh-design.md`

## Global Constraints

- Branch: `feat/shell-refresh`. Commit messages end with the session's `Claude-Session:` line.
- **Edits are live at once:** `~/.config` links into this repo. New files need `bin/dotfiles sync`; deleted files need `bin/dotfiles clean`.
- tmux config must work on tmux 3.2a and later; no `allow-passthrough`.
- No tmux plugin manager. Prefix stays Ctrl-B.
- atuin is zsh on macOS only. zoxide's `cd` is zsh only.
- Never run `brew install` or `brew uninstall`; the user does that.
- The repo has no `tests/` directory, by choice. Check scripts go in `$CHECKS` and are never committed.
- Use throwaway tmux servers only (`tmux -L dfcheck`), never the user's own server.

## Check setup (once, before Task 1)

```bash
export CHECKS=<session scratchpad>/checks; mkdir -p "$CHECKS"
cat > "$CHECKS/pty.py" <<'EOF'
import os, pty, sys
pty.spawn(sys.argv[1:], lambda fd: os.read(fd, 4096), lambda fd: b"")
EOF
for i in {1..10}; do /usr/bin/time -p zsh -lic exit 2>&1 | awk '/real/{print $2}'; done | sort -n | paste -sd' ' - | tee "$CHECKS/startup-before"
```

Baseline measured while planning: 0.05 s in all 10 runs.

---

### Task 1: Prune both shells and add the `diff` wrapper

**Files:**
- Modify: `config/zsh/rc.d/60-aliases.zsh`, `config/zsh/rc.d/50-keybindings.zsh:33`, `config/zsh/rc.d/71-plugins.zsh:47-50,96-101`
- Modify: `config/bash/rc.d/60-aliases.bash`, `config/bash/rc.d/70-functions.bash:29-107`, `config/bash/rc.d/71-tools.bash:56-59`
- Modify: `install/install-ubuntu.sh:166-188,222`, `packages.conf:48,79`, `README.md:131,142,264`
- Delete: `config/zsh/lib/docker.zsh`, `config/bash/lib/docker.bash`, `config/zsh/functions/src`

**Interfaces:**
- Consumes: `command_exists <name>` from `lib/platform.{zsh,bash}`
- Produces: shell function `diff` in both shells

- [ ] **Step 1: Write the failing check**

```bash
mkdir -p "$CHECKS/d/a" "$CHECKS/d/b"
printf 'one\ntwo\n' > "$CHECKS/d/a/f"; printf 'one\nTWO\n' > "$CHECKS/d/b/f"; cp "$CHECKS/d/a/f" "$CHECKS/d/same"
cat > "$CHECKS/diff.sh" <<'EOF'
cd "$CHECKS/d" || exit 1
t() { want=$1; shift; diff "$@" >/dev/tty 2>&1; got=$?; [ "$got" = "$want" ] && echo "ok $*" || echo "FAIL $* want=$want got=$got"; }
t 1 a/f b/f; t 0 a/f same; t 1 -r a b; t 1 -q a/f b/f; t 1 -y a/f b/f; t 1 -c a/f b/f; t 1 -U1 a/f b/f; t 2 a/f missing
[ "$(diff a/f b/f | head -1)" = 2c2 ] && echo "ok piped" || echo "FAIL piped"
case "$(type diff)" in *function*) echo "ok function";; *) echo "FAIL not a function";; esac
for n in fuck src zets desk conf gorepo hidedesktop showdesktop clippaste dsr dsp drun drmid drmc dpsa dnames dl dip dim di dex dcr dlab; do
  type "$n" >/dev/null 2>&1 && echo "FAIL still defined: $n"
done
for n in dc dcu dcd dcl dcre dps clip localip publicip finder; do type "$n" >/dev/null 2>&1 || echo "FAIL missing: $n"; done
echo done
EOF
check_shells() {
  echo "== zsh";  python3 -I "$CHECKS/pty.py" zsh -ic "source $CHECKS/diff.sh" </dev/null | tr -d '\r' | grep -aE '^(ok|FAIL|done)'
  echo "== bash"; python3 -I "$CHECKS/pty.py" /opt/homebrew/bin/bash -ic "source $CHECKS/diff.sh" </dev/null | tr -d '\r' | grep -aE '^(ok|FAIL|done)'
}
check_shells
```

If Homebrew bash is absent, use `/bin/bash`.

- [ ] **Step 2: Run it and confirm it fails**

Expected: `FAIL not a function` and several `FAIL still defined` lines in both shells.

- [ ] **Step 3: Remove the aliases, functions and dead config**

```bash
perl -ni -e 'print unless /^ *alias (zets|desk|conf|gorepo|hidedesktop|showdesktop|clippaste|dsr|dsp|drun|drmid|drmc|dpsa|dnames|dl|dip|dim|di|dex|dcr)=/' \
  config/zsh/rc.d/60-aliases.zsh config/bash/rc.d/60-aliases.bash
git rm -q config/zsh/lib/docker.zsh config/bash/lib/docker.bash config/zsh/functions/src
```

Then delete by hand:
- `50-keybindings.zsh`: the line `bindkey -M viins '^R' history-incremental-pattern-search-backward`
- `71-plugins.zsh`: the `## thefuck` block and the commented `## pyenv` block
- `71-tools.bash`: the `## thefuck` block
- `70-functions.bash`: the `# src:` comment and the whole `src()` function

Replace the Docker section in **both** alias files with:

```bash
# --- Docker ---
alias dc="docker compose"
alias dcu="docker compose up -d"
alias dcd="docker compose down"
alias dcl="docker compose logs"
dcre() { docker compose down "${@}" && docker compose up -d "${@}" && docker compose logs -f "${@}"; }
alias dps="docker ps"
```

- [ ] **Step 4: Add the `diff` wrapper**

In both alias files, replace `command_exists colordiff && alias diff="colordiff"` with the following. This is the zsh version; in bash the last line is `return "${PIPESTATUS[0]}"`.

```zsh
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
  return $pipestatus[1]
}
```

- [ ] **Step 5: Update packages, installer and README**

- `packages.conf`: delete the `thefuck` and `colordiff` lines.
- `install/install-ubuntu.sh`: delete `uv_command`, `install_thefuck` with its comment, and the `run_optional_step "thefuck" ...` line.
- `README.md`:
  - `` `grep`) are macOS-only via `brew`, while `thefuck` is Ubuntu-only. `` → `` `grep`) are macOS-only via `brew`. ``
  - `` `eza` (HTTPS apt repo), `uv`, and `thefuck` — each `` → `` `eza` (HTTPS apt repo), and `uv` — each ``
  - `(Neovim, tree-sitter, eza, uv, thefuck)` → `(Neovim, tree-sitter, eza, uv)`

- [ ] **Step 6: Run the checks**

```bash
bin/dotfiles clean; check_shells
zsh -n config/zsh/rc.d/*.zsh; for f in config/bash/rc.d/*.bash; do bash -n "$f"; done
shellcheck --shell=bash -S warning config/bash/rc.d/*.bash; make .lint-shell
./bootstrap.sh --dry-run --profile full >/dev/null && echo dry-run-ok
git grep -nE 'thefuck|colordiff|docker\.(zsh|bash)|uv_command|-fn\b' -- ':!docs' || echo no-leftovers
```

Expected: only `ok` lines and `done` in both shells, no lint output, `dry-run-ok`, `no-leftovers`.

- [ ] **Step 7: Commit**

```bash
git add -A config install packages.conf README.md
git commit -m "refactor(shell): drop thefuck, colordiff and unused aliases; page diff through delta"
```

---

### Task 2: Let zoxide take over `cd` (zsh)

**Files:**
- Modify: `config/zsh/rc.d/71-plugins.zsh` (last block)

**Interfaces:**
- Produces: functions `cd` and `cdi`, alias `z`

- [ ] **Step 1: Write the failing check**

```bash
mkdir -p "$CHECKS/zo" "$CHECKS/home/alpha-site"
cat > "$CHECKS/cd.zsh" <<'EOF'
export _ZO_DATA_DIR=$CHECKS/zo
command zoxide add "$CHECKS/home/alpha-site"
ok() { [[ $1 == $2 ]] && print "ok $3" || print "FAIL $3: got $1 want $2" }
ok "${$(whence -w cd)##*: }" function "cd is a function"
builtin cd /; cd /usr;        ok $PWD /usr "real path"
cd alpha;                     ok ${PWD:t} alpha-site "fuzzy match"
cd - >/dev/null;              ok $PWD /usr "dash"
cd;                           ok $PWD $HOME "no argument"
cd nosuchdirzz 2>/dev/null;   ok $? 1 "no match fails"
eval 'z /usr';                ok $PWD /usr "z alias"
ok $+functions[cdi] 1 "cdi exists"
EOF
zsh -ic "source $CHECKS/cd.zsh" 2>/dev/null | grep -aE 'ok|FAIL'
```

- [ ] **Step 2: Run it and confirm it fails**

Expected: `FAIL cd is a function: got builtin want function`.

- [ ] **Step 3: Implement**

Replace the final `zoxide` block with:

```zsh
## zoxide - cd goes to a path if it exists, else to the best match; cdi picks
## interactively. Keep last: zoxide warns if its hook gets overwritten.
if command_exists zoxide; then
  export _ZO_DATA_DIR=$XDG_DATA_HOME/zoxide
  eval "$(zoxide init zsh --cmd cd)"
  alias z=cd
  # complete_aliases is set, so the alias needs its own completion
  (( $+functions[__zoxide_z_complete] )) && compdef __zoxide_z_complete z
fi
```

- [ ] **Step 4: Run the checks**

Run the Step 1 command again, then `zsh -n config/zsh/rc.d/71-plugins.zsh`.
Expected: eight `ok` lines, no `FAIL`.

Check that Claude Code still gets the builtin:
`grep -c zoxide "$(ls -t ~/.claude/shell-snapshots/snapshot-zsh-*.sh | head -1)"`
Expected: `0`.

- [ ] **Step 5: Commit**

```bash
git add config/zsh/rc.d/71-plugins.zsh
git commit -m "feat(zsh): let zoxide take over cd"
```

---

### Task 3: Atuin for Ctrl-R (zsh, macOS)

**Files:**
- Create: `config/atuin/config.toml`
- Modify: `config/zsh/rc.d/71-plugins.zsh` (after the fzf block), `manifest.conf` (`[standard]`), `packages.conf` (`[standard]`), `README.md`

**Interfaces:**
- Consumes: fzf's Ctrl-R binding, set just before this block
- Produces: widget `atuin-search-viins` on viins `^R`

- [ ] **Step 1: Write the failing check**

It uses a stub, so it runs without atuin installed.

```bash
mkdir -p "$CHECKS/bin" "$CHECKS/cache"
cat > "$CHECKS/bin/atuin" <<'EOF'
#!/bin/sh
[ "$1" = init ] || exit 0
cat <<'Z'
_stub() { :; }
zle -N atuin-search-viins _stub
ZSH_AUTOSUGGEST_STRATEGY=(atuin $ZSH_AUTOSUGGEST_STRATEGY)
bindkey -M viins '^r' atuin-search-viins
Z
EOF
chmod +x "$CHECKS/bin/atuin"
Q='bindkey -M viins "^R"; bindkey -M viins "^T"; bindkey -M viins "^[[A"; print strategy=$ZSH_AUTOSUGGEST_STRATEGY'
echo "== with atuin";    XDG_CACHE_HOME="$CHECKS/cache" PATH="$CHECKS/bin:$PATH" zsh -ic "$Q" 2>/dev/null | grep -aE '\^|strategy'
echo "== without atuin"; zsh -ic "$Q" 2>&1 | grep -aE '\^|strategy|rror'
```

- [ ] **Step 2: Run it and confirm it fails**

Expected: Ctrl-R is `fzf-history-widget` in both cases.

- [ ] **Step 3: Implement**

`config/atuin/config.toml`:

```toml
# Atuin history search (Ctrl-R in zsh). Local only.
auto_sync = false
# Homebrew handles updates
update_check = false
# Up keeps zsh's prefix search; Ctrl-T keeps fzf's file picker
bind_up_arrow = false
bind_ai_resume = false
# Follow the shell's vi insert/normal mode
keymap_mode = "auto"
# Enter puts the command on the prompt to edit instead of running it
enter_accept = false
```

`71-plugins.zsh`, directly after the fzf block and before `## direnv`:

```zsh
## atuin - takes Ctrl-R from fzf above; without atuin, fzf keeps it. Must come
## before zsh-autosuggestions below, which resets the strategy atuin changes.
if command_exists atuin; then
  local atuin_bin="$(command -v atuin)"
  # The resolved path holds the version, so an upgrade gets a fresh cache
  local atuin_cache="$XDG_CACHE_HOME/zsh/atuin_init${${atuin_bin:A}//\//_}"
  # The init script depends on the bind_* settings in config.toml
  if [[ ! -s "$atuin_cache" || "$XDG_CONFIG_HOME/atuin/config.toml" -nt "$atuin_cache" ]]; then
    mkdir -p "${atuin_cache:h}"
    atuin init zsh > "$atuin_cache" 2>/dev/null || rm -f "$atuin_cache"
  fi
  [[ -s "$atuin_cache" ]] && source "$atuin_cache"
fi
```

`manifest.conf`, end of `[standard]`:

```
atuin         tree  config/atuin          {XDG_CONFIG}/atuin      macos
```

`packages.conf`, after `zoxide`:

```
atuin                         atuin               -     -
```

`README.md`:
- Standard tier list: `` `eza`, `zoxide`, `uv` `` → `` `eza`, `zoxide`, `atuin`, `uv` ``
- Platform note: `` `node` and the GNU userland `` → `` `node`, `atuin` and the GNU userland ``
- After the Ubuntu paragraph of the package section, add:

```markdown
**Atuin** (macOS, zsh) replaces Ctrl-R once installed. Import existing history
once per machine with `atuin import zsh`. Sync is off.
```

- [ ] **Step 4: Run the checks**

Run the Step 1 command again. Expected:
- With atuin: `^R` is `atuin-search-viins`
- Without atuin: `^R` is `fzf-history-widget`, no errors
- Both: `^T` is `fzf-file-widget`, Up is `history-beginning-search-backward`, `strategy=history completion`

```bash
bin/dotfiles sync && readlink ~/.config/atuin/config.toml
zsh -n config/zsh/rc.d/71-plugins.zsh && ./bootstrap.sh --dry-run --profile standard >/dev/null && echo ok
```

- [ ] **Step 5: Commit**

```bash
git add config/atuin config/zsh/rc.d/71-plugins.zsh manifest.conf packages.conf README.md
git commit -m "feat(zsh): use atuin for Ctrl-R on macOS"
```

---

### Task 4: tmux config and kitty key hand-off

**Files:**
- Create: `config/tmux/tokyonight_moon.conf`
- Modify: `config/tmux/tmux.conf` (append), `config/kitty/kitty.conf:65-69`, `config/zsh/rc.d/90-window.zsh` (append), `README.md`

**Interfaces:**
- Produces: kitty user variable `IS_TMUX` (set by tmux, cleared by zsh); tmux root bindings `M-h/j/k/l` that read the pane option `@pane-is-vim`, which Task 5's plugin sets

- [ ] **Step 1: Write the failing check**

```bash
cat > "$CHECKS/tmux.sh" <<'EOF'
T="tmux -L dfcheck"; C=$HOME/.config/tmux/tmux.conf
$T kill-server 2>/dev/null
$T -f "$C" new-session -d -x 120 -y 40 -c /usr 2>&1; sleep 1
has() { case "$2" in *"$3"*) echo "ok $1";; *) echo "FAIL $1: $2";; esac; }
$T source-file "$C" && echo "ok reload"
has theme "$($T show -gv status-style)" 1e2030
has clock "$($T show -gv status-right)" '%H:%M'
has base-index "$($T show -gv base-index)" 1
has clipboard "$($T show -sv set-clipboard)" on
has copy "$($T list-keys -T copy-mode-vi y)" copy-selection
has alt-h "$($T list-keys -T root M-h)" pane-is-vim
has split "$($T list-keys -T prefix '|')" pane_current_path
$T kill-server
TERM=xterm-256color python3 -I "$CHECKS/pty.py" $T -f "$C" new-session 'sleep 2' </dev/null > "$CHECKS/hook.out" 2>&1
has kitty-var "$(grep -ac 'SetUserVar=IS_TMUX=MQ==' "$CHECKS/hook.out")" 1
$T kill-server 2>/dev/null
out=$(env -u TMUX KITTY_WINDOW_ID=1 python3 -I "$CHECKS/pty.py" zsh -ic '_tmux_var_clear' </dev/null | cat -v)
has zsh-clear "$out" 'SetUserVar=IS_TMUX^G'
EOF
bash "$CHECKS/tmux.sh"
```

- [ ] **Step 2: Run it and confirm it fails**

Expected: `ok reload`, then `FAIL` for theme, base-index, alt-h, split, kitty-var and zsh-clear.

- [ ] **Step 3: Write the theme**

`config/tmux/tokyonight_moon.conf`:

```tmux
# Tokyo Night Moon for tmux, matching kitty and Neovim.
# Adapted from tokyonight.nvim extras/tmux; no plugins needed.
set -g mode-style "fg=#82aaff,bg=#3b4261"
set -g message-style "fg=#82aaff,bg=#3b4261"
set -g message-command-style "fg=#82aaff,bg=#3b4261"
set -g pane-border-style "fg=#3b4261"
set -g pane-active-border-style "fg=#82aaff"

set -g status-style "fg=#82aaff,bg=#1e2030"
set -g status-left-length 40
set -g status-right-length 60
# The session name turns yellow while the prefix is active
set -g status-left "#{?client_prefix,#[bg=#ffc777],#[bg=#82aaff]}#[fg=#1b1d2b]#[bold] #S #[default] "
set -g status-right "#[fg=#828bb8]%Y-%m-%d %H:%M #[fg=#1b1d2b]#[bg=#82aaff]#[bold] #h "

setw -g window-status-separator ""
setw -g window-status-style "fg=#828bb8,bg=#1e2030"
setw -g window-status-activity-style "underscore,fg=#828bb8,bg=#1e2030"
setw -g window-status-format " #I #W#{?window_zoomed_flag, +,} "
setw -g window-status-current-format "#[fg=#82aaff]#[bg=#3b4261]#[bold] #I #W#{?window_zoomed_flag, +,} "
```

- [ ] **Step 4: Extend `tmux.conf`**

Append:

```tmux
# Windows and panes count from 1
set -g base-index 1
setw -g pane-base-index 1

# Splits and new windows stay in the current pane's directory
bind '"' split-window -v -c "#{pane_current_path}"
bind % split-window -h -c "#{pane_current_path}"
bind - split-window -v -c "#{pane_current_path}"
bind | split-window -h -c "#{pane_current_path}"
bind c new-window -c "#{pane_current_path}"

# Copy: v selects, y copies. set-clipboard sends the text to the terminal's
# clipboard (OSC 52), which also works over SSH.
set -s set-clipboard on
bind -T copy-mode-vi v send-keys -X begin-selection
bind -T copy-mode-vi y send-keys -X copy-selection-and-cancel

# Alt-h/j/k/l moves between panes. Neovim panes get the key instead:
# smart-splits sets @pane-is-vim and moves on into tmux at its own edge.
bind -n M-h if -F '#{@pane-is-vim}' { send-keys M-h } { select-pane -L }
bind -n M-j if -F '#{@pane-is-vim}' { send-keys M-j } { select-pane -D }
bind -n M-k if -F '#{@pane-is-vim}' { send-keys M-k } { select-pane -U }
bind -n M-l if -F '#{@pane-is-vim}' { send-keys M-l } { select-pane -R }

# kitty keeps Alt-h/j/k/l for its own windows unless the window has IS_TMUX
# (see kitty.conf). client-attached does not fire for new-session; this does.
# The zsh prompt clears the variable (rc.d/90-window.zsh).
set-hook -g client-session-changed { run-shell "printf '\\033]1337;SetUserVar=IS_TMUX=MQ==\\007' > '#{client_tty}'" }

source-file -q ~/.config/tmux/tokyonight_moon.conf
```

- [ ] **Step 5: Hand the keys over in kitty and clear the flag in zsh**

`kitty.conf`, replace the comment and the four `IS_NVIM` lines with:

```
# Unset the mapping to pass the keys to neovim and tmux
map --when-focus-on "var:IS_NVIM or var:IS_TMUX" alt+j
map --when-focus-on "var:IS_NVIM or var:IS_TMUX" alt+k
map --when-focus-on "var:IS_NVIM or var:IS_TMUX" alt+h
map --when-focus-on "var:IS_NVIM or var:IS_TMUX" alt+l
```

`90-window.zsh`, append:

```zsh
# tmux sets IS_TMUX on the kitty window so kitty passes it Alt-h/j/k/l
# (tmux.conf). A prompt outside tmux means tmux is gone, even after a dropped
# SSH session, so give the keys back to kitty.
if [[ -z "$TMUX" && ( -n "$KITTY_WINDOW_ID" || "$TERM" == xterm-kitty ) ]]; then
    autoload -Uz add-zsh-hook
    _tmux_var_clear() { print -n '\e]1337;SetUserVar=IS_TMUX\a' }
    add-zsh-hook precmd _tmux_var_clear
fi
```

`README.md`, after the existing line about `tmux-256color`, add:

```markdown
- tmux: Alt-h/j/k/l moves between panes (right Option on macOS), `y` in copy
  mode reaches the local clipboard, also over SSH
```

- [ ] **Step 6: Run the checks**

```bash
bin/dotfiles sync && bash "$CHECKS/tmux.sh" && zsh -n config/zsh/rc.d/90-window.zsh
kitty +runpy "
from kitty.config import load_config
o = load_config('$HOME/.config/kitty/kitty.conf')
print(sum('IS_TMUX' in str(d.options.when_focus_on) for v in o.keyboard_modes[''].keymap.values() for d in v))"
```

Expected: only `ok` lines, then `4`.

- [ ] **Step 7: Commit**

```bash
git add config/tmux config/kitty/kitty.conf config/zsh/rc.d/90-window.zsh README.md
git commit -m "feat(tmux): add theme, clipboard copy and Alt-hjkl pane movement"
```

---

### Task 5: Neovim moves into tmux panes

**Files:**
- Modify: `config/nvim/lua/kostevski/plugins/ui/splits.lua`, `config/nvim/lazy-lock.json`

**Interfaces:**
- Consumes: tmux bindings from Task 4
- Produces: pane option `@pane-is-vim` while Neovim runs in tmux

- [ ] **Step 1: Write the failing check**

Sandboxed data dir, so the live plugins are untouched.

```bash
SB="$CHECKS/nvim"; mkdir -p "$SB/data" "$SB/state" "$SB/cache" "$SB/config"
cp -Rc ~/.local/share/nvim "$SB/data/nvim"; ln -sfn "$PWD/config/nvim" "$SB/config/nvim"
cat > "$CHECKS/nvim.sh" <<'EOF'
T="tmux -L dfcheck"; $T kill-server 2>/dev/null
$T -f ~/.config/tmux/tmux.conf new-session -d -x 160 -y 40 -c /usr; $T split-window -h; $T select-pane -L
E="env XDG_DATA_HOME=$SB/data XDG_STATE_HOME=$SB/state XDG_CACHE_HOME=$SB/cache XDG_CONFIG_HOME=$SB/config"
$T send-keys "$E nvim" Enter; sleep 25
L=$($T list-panes -F '#{pane_id}' | head -1)
echo "pane-is-vim=$($T show -pv -t "$L" @pane-is-vim) active=$($T display -p '#{pane_index}')"
$T send-keys -t "$L" M-l; sleep 2
echo "after Alt-l active=$($T display -p '#{pane_index}')"
$T send-keys -t "$L" ':qa!' Enter; sleep 2
echo "after quit pane-is-vim=$($T show -pv -t "$L" @pane-is-vim)"
$T kill-server
EOF
export SB; bash "$CHECKS/nvim.sh"; git diff --stat config/nvim/lazy-lock.json
```

- [ ] **Step 2: Run it and confirm it fails**

Expected: `pane-is-vim=` is empty and the active pane stays `1` after Alt-l.

- [ ] **Step 3: Implement**

`splits.lua`, replace the comment, `dependencies` and `backend`:

```lua
  -- Must load at startup: kitty and tmux hand Alt-h/j/k/l to Neovim only once
  -- the backend has set IS_NVIM (kitty) or @pane-is-vim (tmux)
  lazy = false,
  dependencies = {
    { "smart-splits-nvim/backend-kitty", main = "smart-splits-backend-kitty", opts = {} },
    { "smart-splits-nvim/backend-tmux", main = "smart-splits-backend-tmux", opts = {} },
  },
```

```lua
      -- tmux first: it is the inner multiplexer when both are present
      backend = { "smart-splits-backend-tmux", "smart-splits-backend-kitty" },
```

`lazy-lock.json`, after the `backend-kitty` line:

```json
  "backend-tmux": { "branch": "master", "commit": "9e9e6aa9b3eb7a8d3896a993611622ac97abff52" },
```

- [ ] **Step 4: Run the checks**

The first start installs the plugin and may rewrite the lock file. Save the edited lock, run twice, then restore it:

```bash
cp config/nvim/lazy-lock.json "$CHECKS/lock"; bash "$CHECKS/nvim.sh"; cp "$CHECKS/lock" config/nvim/lazy-lock.json; bash "$CHECKS/nvim.sh"
cp "$CHECKS/lock" config/nvim/lazy-lock.json; git diff --stat config/nvim/lazy-lock.json
stylua --check config/nvim && luac -p config/nvim/lua/kostevski/plugins/ui/splits.lua && echo lua-ok
```

Expected on the second run:
- `pane-is-vim=` has a value and `active=1`
- After Alt-l: `active=2`
- After quit: `pane-is-vim=` is empty
- Lock file diff is one added line; `lua-ok`

- [ ] **Step 5: Commit**

```bash
git add config/nvim
git commit -m "feat(nvim): cross into tmux panes with Alt-hjkl"
```

---

### Task 6: Final verification

- [ ] **Step 1: Full checks**

```bash
make .lint-shell && stylua --check config/nvim && zsh -n config/zsh/rc.d/*.zsh && echo lint-ok
bin/dotfiles clean; bin/dotfiles status | tail -4
./bootstrap.sh --dry-run --profile full >/dev/null && echo dry-run-ok
for i in {1..10}; do /usr/bin/time -p zsh -lic exit 2>&1 | awk '/real/{print $2}'; done | sort -n | paste -sd' ' -; cat "$CHECKS/startup-before"
git status --short; git log --oneline main..
```

Expected: `lint-ok`, 0 broken and 0 missing links, `dry-run-ok`, startup at most 15 ms slower, clean tree.

- [ ] **Step 2: Steps for the user**

1. `brew install atuin && atuin import zsh`, then open a new shell and press Ctrl-R.
2. Re-run the startup timing with atuin installed; same 15 ms limit.
3. Reload kitty's config, start `tmux` in kitty, split, and press right Option + h/l. Detach, and check that kitty has the keys back.
4. On a server over SSH, in tmux: select with `v`, copy with `y`, paste on the Mac.
5. Start Neovim once so it installs `backend-tmux`.
6. Optional: `brew uninstall thefuck colordiff`.
