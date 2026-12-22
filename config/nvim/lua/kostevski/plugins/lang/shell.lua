local lang = require("kostevski.utils.lang")

-- .editorconfig properties Neovim resolved for this file, if any set indentation
local function has_indent_rule(buf)
  local rules = vim.b[buf].editorconfig or {}
  return rules.indent_style ~= nil or rules.indent_size ~= nil
end

-- sh and bash get bashls, which runs shellcheck itself. Neither supports zsh,
-- so zsh only gets `zsh -n` (lsp/lint.lua).
return lang.register({
  name = "shell",
  filetypes = { "sh", "bash", "zsh" },
  native_lsp = true, -- after/lsp/bashls.lua handles LSP config
  lsp_server = "bashls",
  mason_packages = { "shellcheck" },
  -- Without project settings shfmt would rewrite every script's indentation
  autoformat = has_indent_rule,
  formatters = {
    list = { "shfmt" },
    tools = { "shfmt" },
    config = {
      shfmt = {
        -- Any formatting flag makes shfmt ignore .editorconfig
        args = function(_, ctx)
          local args = { "-filename", "$FILENAME" }
          if not has_indent_rule(ctx.buf) then
            local indent = vim.bo[ctx.buf].expandtab and ctx.shiftwidth or 0
            vim.list_extend(args, { "-i", tostring(indent), "-ci" })
            if vim.bo[ctx.buf].filetype == "zsh" then
              vim.list_extend(args, { "-ln", "zsh" })
            end
          end
          return args
        end,
      },
    },
  },
  treesitter_parsers = { "bash", "zsh" },
})
