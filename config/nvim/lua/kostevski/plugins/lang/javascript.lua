local lang = require("kostevski.utils.lang")

-- JavaScript and TypeScript
return lang.register({
  name = "javascript",
  filetypes = { "javascript", "javascriptreact", "typescript", "typescriptreact" },
  native_lsp = true, -- after/lsp/ts_ls.lua handles LSP config
  root_markers = {
    "package.json",
    "tsconfig.json",
    "jsconfig.json",
    ".git",
  },
  lsp_server = "ts_ls",
  autoformat = Utils.format.has_prettier_config,
  formatters = {
    list = { "prettierd" },
    tools = { "prettierd" },
  },
  linters = {
    -- Reports nothing in projects without an ESLint config
    list = { "eslint_d" },
    tools = { "eslint_d" },
  },
  treesitter_parsers = { "javascript", "jsdoc", "typescript", "tsx" },
  settings = {
    expandtab = true,
    shiftwidth = 2,
    tabstop = 2,
    softtabstop = 2,
  },
  additional_plugins = {
    -- Close and rename JSX tags
    {
      "windwp/nvim-ts-autotag",
      ft = { "javascriptreact", "typescriptreact" },
      opts = {},
    },
  },
})
