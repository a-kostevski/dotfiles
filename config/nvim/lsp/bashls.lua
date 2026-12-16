---@brief
---
--- https://github.com/bash-lsp/bash-language-server
---
--- Bash language server. Runs shellcheck itself and honors .shellcheckrc.
--- Not for zsh: neither the server nor shellcheck supports it.

return {
  cmd = { "bash-language-server", "start" },
  filetypes = { "sh", "bash" },
  root_markers = { ".shellcheckrc", ".git" },
  settings = {
    bashIde = {
      -- Not recursive, so opening a script in ~ does not scan all of it
      globPattern = "*@(.sh|.inc|.bash|.command)",
    },
  },
  -- No on_attach format-on-save here: conform.nvim owns formatting; an LSP
  -- BufWritePre format would double-format shell buffers
}
