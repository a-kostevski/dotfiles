return {
  "smart-splits-nvim/smart-splits.nvim",
  -- Must load at startup: kitty and tmux hand Alt-h/j/k/l to Neovim only once
  -- the backend has set IS_NVIM (kitty) or @pane-is-vim (tmux)
  lazy = false,
  dependencies = {
    { "smart-splits-nvim/backend-kitty", main = "smart-splits-backend-kitty", opts = {} },
    { "smart-splits-nvim/backend-tmux", main = "smart-splits-backend-tmux", opts = {} },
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
      -- tmux first: it is the inner multiplexer when both are present
      backend = { "smart-splits-backend-tmux", "smart-splits-backend-kitty" },
      -- not every terminal this config runs in is kitty
      warn_if_unusable = false,
    },
  },
}
