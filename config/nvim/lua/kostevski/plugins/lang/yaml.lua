local lang = require("kostevski.utils.lang")

return lang.register({
  name = "yaml",
  filetypes = { "yaml" },
  native_lsp = true, -- after/lsp/yamlls.lua handles LSP config
  lsp_server = "yamlls",
  -- Reindenting on save makes noisy diffs; :Format still works
  autoformat = function()
    return false
  end,
  additional_plugins = {
    -- Schemas for yamlls; loaded when after/lsp/yamlls.lua requires it
    {
      "b0o/SchemaStore.nvim",
      lazy = true,
      version = false,
    },
  },
})
