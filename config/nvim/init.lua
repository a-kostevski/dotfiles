local version = vim.version()
if vim.fn.has("nvim-0.13") ~= 1 then
  error(
    string.format(
      "This Neovim configuration requires Neovim 0.13.0 or newer (found %d.%d.%d).",
      version.major,
      version.minor,
      version.patch
    )
  )
end

-- Enable the experimental Lua module loader for better startup performance
vim.loader.enable()

-- Plugins still call vim.F.if_nil, which is deprecated and goes away in 0.15.
-- It only forwards to vim.nonnil, so alias it; remove once plugins have migrated.
vim.F = vim.F or {}
vim.F.if_nil = vim.nonnil

require("kostevski").setup()
