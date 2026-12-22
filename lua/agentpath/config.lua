local M = {}

---@class agentpath.Config
M.defaults = {
  -- `pockagent` writes references as pockagent reads them, `@src/app.ts:14-16`.
  -- Templates you set yourself in `format` still win.
  preset = 'default',
  format = {
    no_selection = '@{path}',
    single_line = '@{path} line {line}',
    multi_line = '@{path} lines {start}-{end}',
  },
  -- What `{path}` is relative to: 'cwd', a list of root markers such as { '.git' }, or a
  -- function(path) returning a folder. Files outside it get an absolute path.
  root = 'cwd',
  -- 'relative' (to `root`) or 'absolute'.
  path_style = 'relative',
  -- 'when_needed' quotes paths with spaces, 'always' or 'never'.
  path_quoting = 'when_needed',
  -- With nothing selected: 'file' for the whole file, or 'line' for the cursor's line.
  empty_selection = 'file',
  -- When the buffer has unsaved changes: 'save' first, 'warn' after copying, or 'ignore'.
  unsaved_files = 'save',
  -- Where references are copied.
  register = '+',

  symbol = { include = false, format = ' (in {symbol})' },
  git = { include = false, format = ' (branch: {branch}, commit: {shortCommit})' },
  permalink = { include = false, format = '\n{permalink}' },
  -- `max_lines` caps {code} and {selection}; 0 means no limit.
  snippet = { include = false, format = '\n{fence}{language}\n{code}\n{fence}', max_lines = 0 },
  diff = { include = false, format = '\nUncommitted changes:\n{fence}diff\n{diff}\n{fence}' },
  diagnostics = { include = false, format = '\nProblems:\n{diagnostics}' },

  pockagent = {
    -- Where pockagent's command-line tool is. Its script names the socket that `ask` talks to.
    command = '~/.local/bin/pockagent',
    -- `provider/model`, or empty for pockagent's default.
    model = '',
    -- Link new chats from `send` to the root folder.
    link_folder = true,
    problem_question = 'What’s causing this problem, and how do I fix it?',
  },
}

---@type agentpath.Config
M.options = vim.deepcopy(M.defaults)

--- The `format` templates passed to setup, which win over the preset's.
local user_format = {}

---@param opts? table
function M.setup(opts)
  opts = opts or {}
  M.options = vim.tbl_deep_extend('force', vim.deepcopy(M.defaults), opts)
  user_format = vim.deepcopy(opts.format or {})
end

---@alias agentpath.Target
---| 'clipboard' # copied, in the user's format
---| 'link' # into a new pockagent chat, as `@/abs/path:14-16` mentions
---| 'ask' # asked about in the panel, attached as text with the code in it

---@class agentpath.Resolved
---@field options agentpath.FormatOptions
---@field path_style 'relative'|'absolute'
---@field path_quoting 'when_needed'|'always'|'never'
---@field empty_selection 'file'|'line'
---@field unsaved_files 'save'|'warn'|'ignore'
---@field max_lines integer

--- The templates and sections for one copy.
---@param read? { target?: agentpath.Target, force_snippet?: boolean, force_diagnostics?: boolean }
---@return agentpath.Resolved
function M.resolve(read)
  read = read or {}
  local c = M.options
  local target = read.target or 'clipboard'
  local to_pockagent = target ~= 'clipboard'
  local mentions = to_pockagent or c.preset == 'pockagent'

  local function template(name)
    -- Under the preset, a template you set yourself still wins. Sent to pockagent, mentions always do.
    if mentions and (to_pockagent or user_format[name] == nil) then
      return '{mention}'
    end
    return c.format[name]
  end

  local sections = {}
  local function section(name, requires, block, include)
    if include then
      table.insert(sections, { template = c[name].format, requires = requires, block = block })
    end
  end
  section('symbol', 'symbol', false, c.symbol.include)
  section('git', 'commit', false, c.git.include)
  section('permalink', 'permalink', false, c.permalink.include)
  -- pockagent attaches the lines a link mentions, so the code itself would be there twice.
  section('snippet', 'code', true, read.force_snippet or (target ~= 'link' and c.snippet.include))
  section('diff', 'diff', true, c.diff.include)
  section('diagnostics', 'diagnostics', true, read.force_diagnostics or c.diagnostics.include)

  return {
    options = {
      templates = {
        no_selection = template('no_selection'),
        single_line = template('single_line'),
        multi_line = template('multi_line'),
      },
      sections = sections,
    },
    -- A link's chat may not be linked to this folder, and an absolute path resolves anywhere.
    path_style = target == 'link' and 'absolute' or c.path_style,
    path_quoting = c.path_quoting,
    empty_selection = c.empty_selection,
    unsaved_files = c.unsaved_files,
    max_lines = c.snippet.max_lines or 0,
  }
end

--- The register to copy to: the one in the settings, or the unnamed register, with a warning,
--- when the settings name the clipboard and there's no clipboard tool.
---@return string
function M.register()
  local register = M.options.register
  if (register == '+' or register == '*') and vim.fn.has('clipboard') == 0 then
    vim.notify(
      'Agent Path: no clipboard tool found, so it’s in the unnamed register. See :checkhealth agentpath.',
      vim.log.levels.WARN
    )
    return '"'
  end
  return register
end

--- The folder `{path}` is relative to, for a file or folder.
---@param path string
---@return string
function M.root_for(path)
  local root = M.options.root
  local found
  if type(root) == 'function' then
    found = root(path)
  elseif type(root) == 'table' or (type(root) == 'string' and root ~= 'cwd') then
    found = vim.fs.root(path, root)
  end
  return vim.fs.normalize(found or vim.fn.getcwd())
end

return M
