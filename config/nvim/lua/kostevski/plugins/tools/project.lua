return {
  {
    "ahmedkhalf/project.nvim",
    event = "VeryLazy",
    opts = {
      manual_mode = true,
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
