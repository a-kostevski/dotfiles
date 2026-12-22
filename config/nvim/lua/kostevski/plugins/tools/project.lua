return {
  {
    "ahmedkhalf/project.nvim",
    event = "VeryLazy",
    opts = {
      manual_mode = true, -- automatic mode changes the cwd on every BufEnter
      patterns = {
        ".git",
        ".hg",
        ".svn",
        ".bzr",
        "lua",
        "Makefile",
        "package.json",
        "Cargo.toml",
        "yarn.lock",
      },
      -- "lsp" detection calls vim.lsp.buf_get_clients(), removed from Neovim
      detection_methods = { "pattern" },
    },
    config = function(_, opts)
      require("project_nvim").setup(opts)

      -- Record visited repositories for the picker without changing the cwd
      local history = require("project_nvim.utils.history")
      local seen = {}
      local function record(buf)
        if vim.bo[buf].buftype ~= "" or vim.api.nvim_buf_get_name(buf) == "" then
          return
        end
        local root = vim.fs.root(buf, { { ".git", ".hg", ".svn" } })
        if root and not seen[root] then
          seen[root] = true
          table.insert(history.session_projects, root)
        end
      end
      vim.api.nvim_create_autocmd("BufEnter", {
        group = vim.api.nvim_create_augroup("project_history", { clear = true }),
        callback = function(event)
          record(event.buf)
        end,
      })
      record(vim.api.nvim_get_current_buf())

      Utils.plugin.on_load("telescope.nvim", function()
        require("telescope").load_extension("projects")
      end)
    end,
  },
  {
    "nvim-telescope/telescope.nvim",
    optional = true,
    keys = {
      {
        "<leader>fp",
        function()
          vim.cmd("Telescope projects")
        end,
        desc = "Projects",
      },
    },
  },
}
