return {
  "smart-splits-nvim/smart-splits.nvim",
  version = "^3.0.0",
  -- Must load at startup: kitty.conf hands Alt-h/j/k/l to Neovim only once the
  -- kitty backend has set the IS_NVIM user variable
  lazy = false,
  dependencies = {
    { "smart-splits-nvim/backend-kitty", main = "smart-splits-backend-kitty", opts = {} },
  },
  keys = {
    {
      "<A-h>",
      function()
        require("smart-splits").move_cursor_left()
      end,
      desc = "Move to left window",
    },
    {
      "<A-l>",
      function()
        require("smart-splits").move_cursor_right()
      end,
      desc = "Move to right window",
    },
    {
      "<A-j>",
      function()
        require("smart-splits").move_cursor_down()
      end,
      desc = "Move to below window",
    },
    {
      "<A-k>",
      function()
        require("smart-splits").move_cursor_up()
      end,
      desc = "Move to above window",
    },
  },
  opts = {
    ignored_filetypes = { "NvimTree" },
    mux = {
      backend = "smart-splits-backend-kitty",
      -- not every terminal this config runs in is kitty
      warn_if_unusable = false,
    },
  },
}
