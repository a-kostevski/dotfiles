return {
  "smart-splits-nvim/smart-splits.nvim",
  -- Last v2 release: v3 drops the bundled kitty kittens for a separate backend plugin
  tag = "v2.1.1-final",
  build = "./kitty/install-kittens.bash",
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
  },
}
