-- Files and folders picked in a file explorer buffer (oil.nvim, netrw) or a directory buffer.

local M = {}

---@param bufnr integer
---@param first integer
---@param last integer
---@return string[]?
local function oil_paths(bufnr, first, last)
  local ok, oil = pcall(require, 'oil')
  if not ok then
    return nil
  end
  -- Nil for oil's non-local adapters, such as ssh.
  local dir = oil.get_current_dir(bufnr)
  if not dir then
    return nil
  end
  local paths = {}
  for line = first, last do
    local entry = oil.get_entry_on_line(bufnr, line)
    if entry and entry.name ~= '..' then
      table.insert(paths, dir .. entry.name)
    end
  end
  -- On a blank line, or on `..`: the folder itself.
  return #paths > 0 and paths or { dir }
end

---@param bufnr integer
---@param first integer
---@param last integer
---@return string[]?
local function netrw_paths(bufnr, first, last)
  local dir = vim.b[bufnr].netrw_curdir
  if not dir then
    return nil
  end
  local paths = {}
  for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, first - 1, last, false)) do
    -- netrw's thin listing marks folders with / and executables with *, links with @.
    local name = line:gsub('[/*@|]$', '')
    if name ~= '' and name ~= '.' and name ~= '..' and not name:find('^"') then
      local path = vim.fs.joinpath(dir, name)
      if vim.uv.fs_stat(path) then
        table.insert(paths, path)
      end
    end
  end
  return #paths > 0 and paths or { dir }
end

--- The paths picked on lines `first` to `last`, or nil when the buffer isn't an explorer.
---@param bufnr integer
---@param first integer
---@param last integer
---@return string[]?
function M.paths(bufnr, first, last)
  local filetype = vim.bo[bufnr].filetype
  if filetype == 'oil' then
    return oil_paths(bufnr, first, last)
  end
  if filetype == 'netrw' then
    return netrw_paths(bufnr, first, last)
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name ~= '' and vim.fn.isdirectory(name) == 1 then
    return { name }
  end
  return nil
end

return M
