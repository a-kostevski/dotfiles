local lang = require("kostevski.utils.lang")

-- Same lookup as ruff: a pyproject.toml only counts with a [tool.ruff] table
local function has_ruff_config(buf)
  return vim.fs.root(buf, function(name, path)
    if name == "ruff.toml" or name == ".ruff.toml" then
      return true
    end
    if name ~= "pyproject.toml" then
      return false
    end
    for line in io.lines(vim.fs.joinpath(path, name)) do
      if line:find("^%s*%[tool%.ruff[%].]") then
        return true
      end
    end
    return false
  end) ~= nil
end

return lang.register({
  name = "python",
  filetypes = { "python" },
  lsp_server = "pyright",
  native_lsp = true, -- lsp/pyright.lua handles LSP config
  root_markers = {
    -- Python-specific
    "pyproject.toml",
    "setup.py",
    "setup.cfg",
    "requirements*.txt",
    "Pipfile",
    "Pipfile.lock",
    "poetry.lock",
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
  autoformat = has_ruff_config,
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
    -- Python DAP plugin
    {
      "mfussenegger/nvim-dap-python",
      ft = "python",
      config = function()
        require("dap-python").setup("uv")
      end,
    },
  },
})
