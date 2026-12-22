local lang = require("kostevski.utils.lang")

return lang.register({
  name = "terraform",
  filetypes = { "terraform", "terraform-vars", "hcl" },
  lsp_server = "terraformls",
  root_markers = {
    ".terraform",
    "*.tf",
    "terraform.tfstate",
    ".terraform.lock.hcl",
  },
  -- No autoformat: tofu fmt has no project config; :Format still works
  formatters = {
    list = { "tofu" },
    tools = {}, -- tofu installed separately, not via mason
    config = {
      tofu = {
        command = "tofu",
        args = { "fmt", "-" },
        stdin = true,
      },
    },
  },
  linters = {
    list = { "tflint" },
    tools = { "tflint" },
  },
  -- treesitter_parsers disabled: hcl/terraform have install issues on nvim-treesitter main branch
  treesitter_parsers = {},
  settings = {
    expandtab = true,
    shiftwidth = 2,
    tabstop = 2,
  },
})
