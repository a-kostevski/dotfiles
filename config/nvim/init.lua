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

-- Plugins still use these old names, which are deprecated and go away in 0.15.
-- Neovim only renamed them, so alias each one; remove once plugins have migrated.
vim.F = vim.F or {}
vim.F.if_nil = vim.nonnil
vim.uri_decode = vim.uri.decode
vim.uri_encode = vim.uri.encode
vim.uri_from_bufnr = vim.uri.from_buf
vim.uri_from_fname = vim.uri.from_fname
vim.uri_to_bufnr = vim.uri.to_buf
vim.uri_to_fname = vim.uri.to_fname

require("kostevski").setup()
