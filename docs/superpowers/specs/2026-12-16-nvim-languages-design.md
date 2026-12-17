# Neovim: shell, Python and YAML

Date: 2026-12-16. Status: implemented.

## Goal

Language servers and diagnostics for shell, Python and YAML, without saving a
file rewriting code the project never asked to have formatted.

## Decisions

| Topic | Decision |
|---|---|
| Shell modules | `bash.lua` merged into `shell.lua`; both claimed `sh` |
| sh, bash | bashls, which runs shellcheck itself; shfmt is the only formatter |
| zsh | `zsh -n` and the zsh parser; bashls and shellcheck do not support zsh |
| Python | pyright for types, ruff for linting and formatting; no black, isort, mypy |
| Python environment | `.venv` only when it exists; diagnostics for open files only |
| YAML | yamlls with SchemaStore; Home Assistant, ESPHome and Compose tags allowed |

## Format on save

`Lang.register` takes `autoformat = function(buf)`, checked at save time.

| Filetype | Formats on save when |
|---|---|
| sh, bash, zsh | `.editorconfig` sets indentation for the file |
| python | `ruff.toml`, `.ruff.toml` or `[tool.ruff]` applies |
| yaml, json, jsonc | Never |
| Others | Always, as before |

`:Format` ignores these rules. `<leader>tf` overrides them in the current
buffer.

## Gotchas

- Neovim applies `.editorconfig` after `FileType`, so a rule cannot be decided
  in a `FileType` autocmd.
- Any shfmt formatting flag, `-ln` included, makes it ignore `.editorconfig`.
- A `root_dir` function in `lsp/*.lua` must call its `on_dir` callback; one that
  returns a path never attaches. Use `root_markers`.
