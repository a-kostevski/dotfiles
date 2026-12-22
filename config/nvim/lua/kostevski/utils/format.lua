--- Format module provides functionality for registering and managing formatters.
--- It allows enabling/disabling autoformatting, resolving active formatters for a buffer,
--- and formatting buffers using registered formatters.
local Format = setmetatable({}, {
  __call = function(m, ...)
    return m.format(...)
  end,
})

Format.formatters = {}

--- Per-filetype rules for format on save: filetype -> fun(buf): boolean.
--- Checked at save time, because .editorconfig is applied after FileType.
--- A filetype without a rule is never formatted on save; :Format still works.
Format.autoformat_rules = {}

--- Builds a rule: format on save only below a formatter config file.
--- @param names string[]: Config file names.
--- @param tool string?: Also accept a pyproject.toml with a [tool.<tool>] table.
--- @return fun(buf: number): boolean
function Format.has_config(names, tool)
  return function(buf)
    return vim.fs.root(buf, function(name, path)
      if vim.tbl_contains(names, name) then
        return true
      end
      if not tool or name ~= "pyproject.toml" then
        return false
      end
      for line in io.lines(vim.fs.joinpath(path, name)) do
        if line:find("^%s*%[tool%." .. vim.pesc(tool) .. "[%].]") then
          return true
        end
      end
      return false
    end) ~= nil
  end
end

--- Rule: format on save only where prettier has a config file or package.json key.
--- conform resolves prettierd's cwd to that directory, and to nil without one.
--- @param buf number
--- @return boolean
function Format.has_prettier_config(buf)
  return require("conform").get_formatter_info("prettierd", buf).cwd ~= nil
end

--- Registers a new formatter.
--- @param formatter table: The formatter to register.
function Format.register(formatter)
  Format.formatters[#Format.formatters + 1] = formatter
  table.sort(Format.formatters, function(a, b)
    return a.priority > b.priority
  end)
end

--- Resolves the active formatters for a buffer.
--- @param buf number: The buffer number (optional).
--- @return table: The resolved formatters.
function Format.resolve(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local have_primary = false
  return vim.tbl_map(function(formatter)
    local sources = formatter.sources(buf)
    local active = #sources > 0 and (not formatter.primary or not have_primary)
    have_primary = have_primary or (active and formatter.primary) or false
    return setmetatable({
      active = active,
      resolved = sources,
    }, { __index = formatter })
  end, Format.formatters)
end

--- Displays information about the formatters for a buffer.
--- @param buf number: The buffer number (optional).
function Format.info(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local gaf = vim.g.autoformat == nil or vim.g.autoformat
  local baf = vim.b[buf].autoformat
  local enabled = Format.enabled(buf)
  local lines = {
    "# Status",
    ("- [%s] global **%s**"):format(gaf and "x" or " ", gaf and "enabled" or "disabled"),
    ("- [%s] buffer **%s**"):format(
      enabled and "x" or " ",
      baf == nil and "inherit" or baf and "enabled" or "disabled"
    ),
  }
  local have = false
  for _, formatter in ipairs(Format.resolve(buf)) do
    if #formatter.resolved > 0 then
      have = true
      lines[#lines + 1] = "\n# " .. formatter.name .. (formatter.active and " ***(active)***" or "")
      for _, line in ipairs(formatter.resolved) do
        lines[#lines + 1] = ("- [%s] **%s**"):format(formatter.active and "x" or " ", line)
      end
    end
  end
  if not have then
    lines[#lines + 1] = "\n***No formatters available for this buffer.***"
  end

  if Utils.notify then
    Utils.notify[enabled and "info" or "warn"](table.concat(lines, "\n"))
  end
end

--- Checks if autoformatting is enabled for a buffer.
--- @param buf number: The buffer number (optional).
--- @return boolean: True if autoformatting is enabled, false otherwise.
function Format.enabled(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local g_autoformat = vim.g.autoformat
  local buf_autoformat = vim.b[buf].autoformat
  -- If the buffer has a local value, use that
  if buf_autoformat ~= nil then
    return buf_autoformat
  end

  if g_autoformat == false then
    return false
  end
  local rule = Format.autoformat_rules[vim.bo[buf].filetype]
  return rule ~= nil and rule(buf)
end

--- Enables or disables autoformatting for a buffer.
--- @param buf number: The buffer number (optional; global toggle when nil).
--- @param enable boolean: True to enable, false to disable.
function Format.enable(buf, enable)
  if enable == nil then
    enable = true
  end

  if buf then
    vim.b[buf].autoformat = enable
  else
    vim.g.autoformat = enable
    vim.b.autoformat = nil
    -- An explicit toggle beats a filetype rule, in this buffer only
    if enable and not Format.enabled() then
      vim.b.autoformat = true
    end
  end
end

--- Formats a buffer using the registered formatters.
--- @param opts table: Options for formatting (optional).
function Format.format(opts)
  opts = opts or {}
  local buf = opts.buf or vim.api.nvim_get_current_buf()

  if not ((opts and opts.force) or Format.enabled(buf)) then
    return
  end

  local formatted = false
  for _, formatter in ipairs(Format.resolve(buf)) do
    if formatter.active then
      formatted = true
      local ok, format = pcall(formatter.format, buf, opts.range)
      if ok then
        return format
      end
      if Utils.notify then
        Utils.notify.error("Formatter '" .. formatter.name .. "' failed")
      end
    end
  end

  if not formatted and opts and opts.force then
    if Utils.notify then
      Utils.notify.warn("No formatter available")
    end
  end
end

--- Sets up the Format module, creating autocmds and user commands.
function Format.setup()
  local format_group = vim.api.nvim_create_augroup("Format", {})
  -- Autoformat autocmd
  vim.api.nvim_create_autocmd("BufWritePre", {
    group = format_group,
    callback = function(event)
      Format.format({ buf = event.buf })
    end,
  })

  -- Manual format
  vim.api.nvim_create_user_command("Format", function(cmd)
    local range
    if cmd.range > 0 then
      local last = vim.api.nvim_buf_get_lines(0, cmd.line2 - 1, cmd.line2, true)[1]
      range = { start = { cmd.line1, 0 }, ["end"] = { cmd.line2, #last } }
    end
    Format.format({ force = true, range = range })
  end, { range = true, desc = "Format selection or buffer" })

  -- Format info
  vim.api.nvim_create_user_command("FormatInfo", function()
    Format.info(vim.api.nvim_get_current_buf())
  end, { desc = "Show info about the formatters for the current buffer" })
end

return Format
