local lang = require("kostevski.utils.lang")

return lang.register({
  name = "python",
  filetypes = { "python" },
  lsp_server = "pyright",
  native_lsp = true, -- after/lsp/pyright.lua handles LSP config
  root_markers = {
    -- Python-specific
    "pyproject.toml",
    "setup.py",
    "setup.cfg",
    "requirements*.txt",
    "Pipfile",
    "Pipfile.lock",
    "pdm.lock",
    "pixi.lock",
    "uv.lock",
    ".python-version",
    ".venv",
    "venv",
    "pyrightconfig.json",
    "pyright.json",
    ".flake8",
    ".pylintrc",
    "pytest.ini",
    ".pytest.ini",
  },
  autoformat = Utils.format.has_config({ "ruff.toml", ".ruff.toml" }, "ruff"),
  formatters = {
    list = { "ruff_format" },
    tools = { "ruff" },
  },
  linters = {
    list = { "ruff" },
    tools = {},
  },
  treesitter_parsers = { "python", "requirements" },
  settings = {
    expandtab = true,
    shiftwidth = 4,
    tabstop = 4,
    softtabstop = 4,
  },
  additional_plugins = {
    -- Python debugging, set up when nvim-dap loads (opts runs just before its config)
    { "mfussenegger/nvim-dap-python", lazy = true },
    {
      "mfussenegger/nvim-dap",
      optional = true,
      opts = function()
        require("dap-python").setup("uv")
      end,
    },
  },
})
