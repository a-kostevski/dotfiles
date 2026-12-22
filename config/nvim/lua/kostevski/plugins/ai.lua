return {
  {
    "greggh/claude-code.nvim",
    cmd = "ClaudeCode",
    keys = {
      { "<leader>aa", "<cmd>ClaudeCode<cr>", desc = "Toggle Claude" },
      { "<leader>ac", "<cmd>ClaudeCodeContinue<cr>", desc = "Continue last conversation" },
      { "<leader>ar", "<cmd>ClaudeCodeResume<cr>", desc = "Pick a conversation" },
    },
    dependencies = {
      "nvim-lua/plenary.nvim", -- Required for git operations
    },
    config = function()
      require("claude-code").setup({
        -- The defaults include <leader>cC, which is the codelens toggle
        keymaps = { toggle = { variants = { continue = false, verbose = false } } },
      })
    end,
  },
}
