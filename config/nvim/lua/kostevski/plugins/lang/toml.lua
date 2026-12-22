local lang = require("kostevski.utils.lang")

return lang.register({
  name = "toml",
  filetypes = { "toml" },
  root_markers = { "tombi.toml", "pyproject.toml", ".git" },
  lsp_server = "tombi",
  autoformat = Utils.format.has_config({ "tombi.toml", ".tombi.toml" }, "tombi"),
  formatters = {
    list = { "tombi" },
    tools = { "tombi" },
  },
  treesitter_parsers = { "toml" },
})
