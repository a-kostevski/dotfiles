---@class LspCapabilities LSP capability checking and configuration utilities
local M = {}

---Get client capabilities to layer on top of Neovim's own defaults
---@param override? table Extra capabilities; wins over blink.cmp's
---@return table capabilities
function M.get_default_capabilities(override)
  local has_blink, blink = pcall(require, "blink.cmp")
  if has_blink then
    return blink.get_lsp_capabilities(override)
  end
  return override or {}
end

---Check if any client for a buffer supports a method
---@param bufnr? integer Buffer number (0 or nil for current)
---@param method string|string[] LSP method(s) to check
---@return boolean has_method True if any client supports the method
function M.has_method(bufnr, method)
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  if type(method) == "table" then
    for _, m in ipairs(method) do
      if M.has_method(bufnr, m) then
        return true
      end
    end
    return false
  end

  if not method:find("/") then
    method = "textDocument/" .. method
  end

  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  for _, client in ipairs(clients) do
    if client:supports_method(method) then
      return true
    end
  end

  return false
end

return M
