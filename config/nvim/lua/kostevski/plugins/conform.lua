return {
  {
    "stevearc/conform.nvim",
    dependencies = { "mason.nvim" },
    lazy = true,
    cmd = "ConformInfo",
    event = { "BufReadPre", "BufNewFile" },
    init = function()
      -- The base formatters below that no enabled language owns
      for _, ft in ipairs({ "css", "html" }) do
        Utils.format.autoformat_rules[ft] = Utils.format.has_prettier_config
      end
      Utils.format.register({
        name = "conform.nvim",
        priority = 100,
        primary = true,
        format = function(buf, range)
          require("conform").format({ bufnr = buf, range = range })
        end,
        sources = function(buf)
          local ret = require("conform").list_formatters(buf)
          return vim.tbl_map(function(v)
            return v.name
          end, ret)
        end,
      })
    end,
    opts = function()
      local opts = {
        default_format_opts = {
          timeout_ms = 3000,
          async = false,
          quiet = false,
          lsp_format = "fallback",
        },
        formatters_by_ft = {
          css = { "prettierd" },
          lua = { "stylua" },
          html = { "prettierd" },
          javascript = { "prettierd" },
          markdown = { "prettierd" },
        },
        formatters = {
          injected = {
            ignore_errors = false,
            lang_to_ext = {
              bash = "sh",
              latex = "tex",
              lua = "lua",
              markdown = "md",
              python = "py",
              javascript = "js",
              rust = "rs",
            },
          },
        },
      }
      return opts
    end,
  },
}
