# Neovim: language support

Date: 2026-12-16. Status: implemented.

## Goal

Language servers and diagnostics for the languages in daily use. Saving does not
reformat shell, Python, YAML or JSON the project never asked to have formatted.

## Decisions

| Topic | Decision |
|---|---|
| Shell modules | `bash.lua` merged into `shell.lua`; both claimed `sh` |
| sh, bash | bashls, which runs shellcheck itself; shfmt is the only formatter |
| zsh | `zsh -n` and the zsh parser; bashls and shellcheck do not support zsh |
| Python | pyright for types, ruff for linting and formatting; no black, isort, mypy |
| Python environment | `.venv` only when it exists; diagnostics for open files only |
| YAML | yamlls with SchemaStore; Home Assistant, ESPHome and Compose tags allowed |
| JSON | jsonls with SchemaStore; prettierd, because jq cannot parse jsonc comments |
| Markdown | marksman; prettierd; markdownlint without MD013 unless the project sets it |
| JavaScript, TypeScript | One module: ts_ls, prettierd, eslint_d; no debug adapter |
| TOML | tombi for server and formatting; nvim-lspconfig deprecates taplo |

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
