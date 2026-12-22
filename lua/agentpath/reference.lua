-- Builds references for a buffer's lines, or for files and folders.

local config = require('agentpath.config')
local diff = require('agentpath.diff')
local format = require('agentpath.format')
local git = require('agentpath.git')
local permalink = require('agentpath.permalink')
local pockagent = require('agentpath.pockagent')
local symbols = require('agentpath.symbols')

local M = {}

local ns = vim.api.nvim_create_namespace('agentpath')

---@class agentpath.Selection
---@field first integer 1-based, inclusive.
---@field last integer
---@field text? string The exact text selected. Whole lines when left out.

---@class agentpath.Built
---@field references string[]
---@field separator string

---@param message string
---@param level? integer
local function notify(message, level)
  vim.notify('Agent Path: ' .. message, level or vim.log.levels.WARN, { title = 'Agent Path' })
end
M.notify = notify

---@param path string
local function strip_slash(path)
  return #path > 1 and path:gsub('/+$', '') or path
end

---@param path string
---@param root string
---@return string?
local function inside(path, root)
  if path == root then
    return '.'
  end
  local prefix = root:sub(-1) == '/' and root or root .. '/'
  return vim.startswith(path, prefix) and path:sub(#prefix + 1) or nil
end

--- The path variables, and `{path}` before it's quoted, for `{mention}`, which quotes it pockagent's way.
---@param path string Absolute, normalized.
---@param resolved agentpath.Resolved
---@param directory boolean
local function path_variables(path, resolved, directory)
  local root = config.root_for(path)
  local relative = inside(path, root)
  if not relative then
    local real_path, real_root = vim.uv.fs_realpath(path), vim.uv.fs_realpath(root)
    relative = real_path and real_root and inside(real_path, real_root) or path
  end
  -- A trailing slash tells agents the reference is a folder.
  local function slashed(p)
    return (directory and p:sub(-1) ~= '/') and p .. '/' or p
  end
  local unquoted = slashed(resolved.path_style == 'absolute' and path or relative)
  return {
    path = format.quote_path(unquoted, resolved.path_quoting),
    absolutePath = format.quote_path(slashed(path), resolved.path_quoting),
    fileName = vim.fs.basename(path),
    workspace = vim.fs.basename(root),
    language = '',
    cell = '',
  },
    unquoted
end

---@param bufnr integer
---@return agentpath.Problem[]
local function problems_for(bufnr)
  local severity = vim.diagnostic.severity
  local problems = {}
  for _, d in ipairs(vim.diagnostic.get(bufnr, { severity = { min = severity.WARN } })) do
    local end_lnum = d.end_lnum or d.lnum
    local end_col = d.end_col or d.col
    table.insert(problems, {
      line = d.lnum + 1,
      -- Like a whole-line selection, a range ending at column 0 of a later line doesn't cover that line.
      end_line = end_lnum + ((end_col == 0 and end_lnum > d.lnum) and 0 or 1),
      severity = d.severity == severity.ERROR and 'error' or 'warning',
      message = d.message,
      source = d.source and tostring(d.source):gsub('%.$', '') or nil,
      code = d.code ~= nil and tostring(d.code) or nil,
    })
  end
  table.sort(problems, function(a, b)
    return a.line < b.line
  end)
  return problems
end

---@param problems agentpath.Problem[]
---@param range? agentpath.Range
local function problems_in(problems, range)
  return format.format_problems(vim.tbl_filter(function(p)
    return not range or (p.line <= range.last and p.end_line >= range.first)
  end, problems))
end

--- Looks up only what the templates use: git, diagnostics and symbols can each be slow or noisy.
---@param path string
---@param resolved agentpath.Resolved
---@param source { bufnr?: integer, directory?: boolean }
---@return table vars, fun(range?: agentpath.Range): table
local function load_context(path, resolved, source)
  local needs = function(...)
    return format.uses(resolved.options, ...)
  end
  local vars, unquoted = path_variables(path, resolved, source.directory or false)

  local g = needs('branch', 'commit', 'shortCommit', 'permalink', 'diff') and git.context(path, source.directory) or nil
  vars.branch = g and g.branch or ''
  vars.commit = g and g.commit or ''
  vars.shortCommit = g and g.short_commit or ''
  local repo_path = g and git.repo_path(g.root, path)
  local file_diff = (g and needs('diff') and not source.directory) and g.diff(path) or ''
  local problems = (needs('diagnostics') and source.bufnr) and problems_for(source.bufnr) or {}

  return vars,
    function(range)
      local link = (g and g.remote_url and repo_path) and permalink.permalink(g.remote_url, g.commit, repo_path, range)
      return vim.tbl_extend('force', vars, {
        symbol = (range and source.bufnr and needs('symbol')) and (symbols.find(source.bufnr, range) or '') or '',
        permalink = link or '',
        diff = diff.hunks_for(file_diff, range),
        diagnostics = problems_in(problems, range),
        mention = pockagent.mention(unquoted, range),
      })
    end
end

--- Agents read files from disk, so flag references whose content on disk doesn't match the buffer.
---@param bufnr integer
---@param resolved agentpath.Resolved
local function warn_if_not_on_disk(bufnr, resolved)
  if resolved.unsaved_files ~= 'ignore' and vim.bo[bufnr].modified then
    notify(
      ('%s has unsaved changes, so agents will read an older version.'):format(
        vim.fs.basename(vim.api.nvim_buf_get_name(bufnr))
      )
    )
  end
end

--- Saves the buffer, keeping track of the selected lines in case format-on-save moves them.
---@param bufnr integer
---@param selection? agentpath.Selection
---@return agentpath.Selection?
local function save(bufnr, selection)
  local marks
  if selection then
    local last_line = vim.api.nvim_buf_get_lines(bufnr, selection.last - 1, selection.last, false)[1] or ''
    marks = {
      vim.api.nvim_buf_set_extmark(bufnr, ns, selection.first - 1, 0, {}),
      vim.api.nvim_buf_set_extmark(bufnr, ns, selection.last - 1, #last_line, { right_gravity = false }),
    }
  end
  vim.api.nvim_buf_call(bufnr, function()
    pcall(vim.cmd, 'silent update')
  end)
  if not marks then
    return selection
  end
  local first = vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, marks[1], {})[1]
  local last = vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, marks[2], {})[1]
  vim.api.nvim_buf_del_extmark(bufnr, ns, marks[1])
  vim.api.nvim_buf_del_extmark(bufnr, ns, marks[2])
  if not first or not last or last < first then
    return selection
  end
  local moved = first + 1 ~= selection.first or last + 1 ~= selection.last
  -- The exact selection can't be tracked through a reformat, so it becomes the whole lines.
  return { first = first + 1, last = last + 1, text = not moved and selection.text or nil }
end

--- A reference to lines of a buffer, or to the whole file. Nil, with a warning, for a buffer with no file.
---@param bufnr integer
---@param selection? agentpath.Selection
---@param read? { target?: agentpath.Target, force_snippet?: boolean, force_diagnostics?: boolean, cursor?: integer }
---@return agentpath.Built?
function M.for_buffer(bufnr, selection, read)
  read = read or {}
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' then
    notify('this buffer hasn’t been saved, so agents can’t read it.')
    return nil
  end
  if name:match('^%a[%w+.-]*://') then
    notify('this buffer isn’t a file on disk.')
    return nil
  end
  local path = vim.fs.normalize(vim.fn.fnamemodify(name, ':p'))
  local resolved = config.resolve(read)

  if resolved.unsaved_files == 'save' and vim.bo[bufnr].modified and vim.bo[bufnr].buftype == '' then
    selection = save(bufnr, selection)
  end
  if not selection and resolved.empty_selection == 'line' then
    local line = read.cursor or vim.api.nvim_win_get_cursor(0)[1]
    selection = { first = line, last = line }
  end

  local _, for_range = load_context(path, resolved, { bufnr = bufnr })
  local reference
  if selection then
    local range = { first = selection.first, last = selection.last }
    local lines = vim.api.nvim_buf_get_lines(bufnr, range.first - 1, range.last, false)
    -- {code} covers the whole lines so it matches the line numbers in the reference.
    local code = table.concat(lines, '\n')
    local vars = vim.tbl_extend('force', for_range(range), {
      language = vim.bo[bufnr].filetype,
      selection = format.truncate_lines(selection.text or code, resolved.max_lines),
      code = format.truncate_lines(code, resolved.max_lines),
    })
    reference = format.format_reference(resolved.options, vars, range)
  else
    local vars = vim.tbl_extend('force', for_range(nil), {
      language = vim.bo[bufnr].filetype,
      selection = '',
      code = '',
    })
    reference = format.format_reference(resolved.options, vars)
  end

  warn_if_not_on_disk(bufnr, resolved)
  return { references = { reference }, separator = format.separator_for(resolved.options) }
end

--- The loaded buffer for a file, matched by its whole path. `bufnr()` would also take a buffer
--- whose name merely contains the path, such as `a.lua.orig` for `a.lua`.
---@param path string
---@return integer?
local function buffer_for(path)
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name ~= '' and vim.api.nvim_buf_is_loaded(bufnr) and vim.fs.normalize(name) == path then
      return bufnr
    end
  end
  return nil
end

--- References to whole files and folders, such as entries in a file explorer.
---@param paths string[]
---@param read? { target?: agentpath.Target }
---@return agentpath.Built
function M.for_paths(paths, read)
  local resolved = config.resolve(read)
  local references = {}
  for _, p in ipairs(paths) do
    local path = strip_slash(vim.fs.normalize(vim.fn.fnamemodify(p, ':p')))
    local stat = vim.uv.fs_stat(path)
    local directory = stat ~= nil and stat.type == 'directory'
    local _, for_range = load_context(path, resolved, {
      directory = directory,
      bufnr = not directory and buffer_for(path) or nil,
    })
    local vars = vim.tbl_extend('force', for_range(nil), { selection = '', code = '', language = '' })
    table.insert(references, format.format_reference(resolved.options, vars))
  end
  return { references = references, separator = format.separator_for(resolved.options) }
end

return M
