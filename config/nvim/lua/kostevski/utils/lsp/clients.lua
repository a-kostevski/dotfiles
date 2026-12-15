---@class LspClients LSP client management utilities
local M = {}

---Get LSP clients for a buffer
---@param bufnr? integer Buffer number (0 or nil for current)
---@param opts? {method?: string, filter?: fun(client: table): boolean}
---@return table[] clients Array of LSP clients
function M.get_clients(bufnr, opts)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  opts = opts or {}

  local clients = vim.lsp.get_clients({ bufnr = bufnr })

  if opts.method then
    clients = vim.tbl_filter(function(client)
      return client:supports_method(opts.method)
    end, clients)
  end

  if opts.filter then
    clients = vim.tbl_filter(opts.filter, clients)
  end

  return clients
end

---Let LSP clients update references for a file rename
---@param from string Current file path
---@param to string New file path
---@param rename? fun(): boolean Moves the file; omit if it has already been moved
---@return boolean renamed False if `rename` reported failure
function M.rename_file(from, to, rename)
  local params = { files = { { oldUri = vim.uri.from_fname(from), newUri = vim.uri.from_fname(to) } } }

  for _, client in ipairs(vim.lsp.get_clients({ method = "workspace/willRenameFiles" })) do
    local resp = client:request_sync("workspace/willRenameFiles", params, 1000)
    if resp and resp.result then
      vim.lsp.util.apply_workspace_edit(resp.result, client.offset_encoding)
    end
  end

  if rename and not rename() then
    return false
  end

  for _, client in ipairs(vim.lsp.get_clients({ method = "workspace/didRenameFiles" })) do
    client:notify("workspace/didRenameFiles", params)
  end
  return true
end

---Rename the current buffer's file on disk and switch its windows to the new file
---@param to string New file path
function M.rename_current_file(to)
  local buf = vim.api.nvim_get_current_buf()
  local from = vim.api.nvim_buf_get_name(buf)
  to = vim.fs.abspath(vim.fs.normalize(to))

  local function fail(msg)
    vim.notify("Rename failed: " .. msg, vim.log.levels.ERROR)
    return false
  end

  local source, target = vim.uv.fs_stat(from), vim.uv.fs_stat(to)
  if not source then
    return fail("save the file first")
  end
  -- Same inode: a case-only rename on a case-insensitive filesystem
  if target and target.ino ~= source.ino then
    return fail(to .. " already exists")
  end

  local renamed = M.rename_file(from, to, function()
    -- After willRenameFiles, whose edits may touch this buffer too
    local ok, err = pcall(vim.cmd.update)
    if not ok then
      return fail(err)
    end
    vim.fn.mkdir(vim.fs.dirname(to), "p")
    ok, err = vim.uv.fs_rename(from, to)
    return ok or fail(err)
  end)
  if not renamed then
    return false
  end

  local wins = vim.fn.win_findbuf(buf)
  local views = vim.tbl_map(function(win)
    return vim.api.nvim_win_call(win, vim.fn.winsaveview)
  end, wins)
  -- Delete first: on a case-only rename bufadd() would find the old buffer
  local scratch = vim.api.nvim_create_buf(false, true)
  vim.bo[scratch].bufhidden = "wipe"
  for _, win in ipairs(wins) do
    vim.api.nvim_win_set_buf(win, scratch)
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  local new = vim.fn.bufadd(to)
  vim.bo[new].buflisted = true
  for i, win in ipairs(wins) do
    vim.api.nvim_win_set_buf(win, new)
    vim.api.nvim_win_call(win, function()
      vim.fn.winrestview(views[i])
    end)
  end
  return true
end

return M
