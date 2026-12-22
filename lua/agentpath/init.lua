-- Agent Path: copy @file references with line ranges for AI coding agents.

local config = require('agentpath.config')
local explorer = require('agentpath.explorer')
local pockagent = require('agentpath.pockagent')
local reference = require('agentpath.reference')

local M = {}

---@param opts? table See `:help agentpath-config`.
function M.setup(opts)
  config.setup(opts)
end

---@class agentpath.Request
---@field selection? agentpath.Selection Lines to reference; the visual selection or count when left out.
---@field range? { line1: integer, line2: integer } A command's range.
---@field target? agentpath.Target
---@field force_snippet? boolean
---@field force_diagnostics? boolean
---@field files? boolean Whether explorer buffers give files and folders. Defaults to true.

local VISUAL = { v = true, V = true, ['\22'] = true }

--- What's selected: the visual selection (leaving visual mode), a command's range, or a count.
---@param request agentpath.Request
---@return agentpath.Selection?
local function selection_for(request)
  if request.selection then
    return request.selection
  end
  local mode = vim.fn.mode()
  if VISUAL[mode] then
    local a, b = vim.fn.getpos('v'), vim.fn.getpos('.')
    local text = table.concat(vim.fn.getregion(a, b, { type = mode }), '\n')
    vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
    return { first = math.min(a[2], b[2]), last = math.max(a[2], b[2]), text = text }
  end
  if request.range then
    local first, last = request.range.line1, request.range.line2
    -- `:'<,'>AgentPath` from visual mode: keep the exact text selected.
    local a, b = vim.fn.getpos("'<"), vim.fn.getpos("'>")
    local text
    if a[2] == first and b[2] == last then
      local kind = vim.fn.visualmode()
      text = table.concat(vim.fn.getregion(a, b, { type = kind ~= '' and kind or 'v' }), '\n')
    end
    return { first = first, last = last, text = text }
  end
  if vim.v.count > 0 then
    local line = vim.api.nvim_win_get_cursor(0)[1]
    return { first = line, last = math.min(line + vim.v.count - 1, vim.api.nvim_buf_line_count(0)) }
  end
  return nil
end

--- References to what's selected in the current buffer, and the file they're in.
---@param request agentpath.Request
---@return agentpath.Built?, string?
local function build(request)
  local bufnr = vim.api.nvim_get_current_buf()
  local selection = selection_for(request)
  local read = {
    target = request.target,
    force_snippet = request.force_snippet,
    force_diagnostics = request.force_diagnostics,
  }

  if request.files ~= false then
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local paths = explorer.paths(bufnr, selection and selection.first or line, selection and selection.last or line)
    if paths then
      return reference.for_paths(paths, read), paths[1]
    end
  end
  local built = reference.for_buffer(bufnr, selection, read)
  return built, vim.api.nvim_buf_get_name(bufnr)
end

---@param built agentpath.Built
local function copy_built(built)
  local text = table.concat(built.references, built.separator)
  local register = config.options.register
  if (register == '+' or register == '*') and vim.fn.has('clipboard') == 0 then
    reference.notify(
      'no clipboard tool found, so the reference is in the unnamed register. See :checkhealth agentpath.'
    )
    register = '"'
  end
  vim.fn.setreg(register, text, 'c')
  local preview = #built.references == 1 and vim.split(text, '\n', { plain = true })[1]
    or (#built.references .. ' references')
  local room = math.max(vim.v.echospace - 8, 10)
  if vim.fn.strdisplaywidth(preview) > room then
    preview = vim.fn.strcharpart(preview, 0, room - 1) .. '…'
  end
  vim.api.nvim_echo({ { 'Copied ' .. preview } }, false, {})
end

--- Copies a reference to the selection, the count's lines, or the file; or to the files picked in
--- an explorer. Works from normal and visual mode.
---@param opts? { code?: boolean, selection?: agentpath.Selection, range?: { line1: integer, line2: integer } }
function M.copy(opts)
  opts = opts or {}
  local built = build({ selection = opts.selection, range = opts.range, force_snippet = opts.code })
  if built then
    copy_built(built)
  end
end

--- Copies the reference with the selected lines under it as a code block.
---@param opts? { selection?: agentpath.Selection, range?: { line1: integer, line2: integer } }
function M.copy_with_code(opts)
  M.copy(vim.tbl_extend('force', opts or {}, { code = true }))
end

--- For `g@`: copies the lines a motion or text object covers, such as `ip` or `af`.
---@param code? boolean With the code under the reference.
---@return string
function M.operator(code)
  M._operator_code = code
  vim.o.operatorfunc = "v:lua.require'agentpath'._operatorfunc"
  return 'g@'
end

---@param kind 'line'|'char'|'block'
function M._operatorfunc(kind)
  local a, b = vim.fn.getpos("'["), vim.fn.getpos("']")
  local mode = ({ line = 'V', char = 'v', block = '\22' })[kind] or 'v'
  local text = table.concat(vim.fn.getregion(a, b, { type = mode }), '\n')
  M.copy({ code = M._operator_code, selection = { first = a[2], last = b[2], text = text } })
end

-- pockagent (https://pockagent.com): a macOS menu bar app for asking models.

local function pockagent_settings()
  local p = config.options.pockagent
  return {
    command = p.command,
    model = vim.trim(p.model or ''),
    link_folder = p.link_folder,
    register = config.options.register,
  }
end

--- Opens a new pockagent chat with the references in its composer, linked to the root folder.
--- pockagent fills it in and waits: links never send. Too long for a link, they're copied instead.
---@param built agentpath.Built
---@param scope string A path the chat's folder is found from.
local function open_in_pockagent(built, scope)
  local settings = pockagent_settings()
  local folder = settings.link_folder and config.root_for(vim.fs.normalize(scope)) or nil
  local text = table.concat(built.references, built.separator) .. '\n\n'
  local function on_error()
    reference.notify('couldn’t open pockagent. Is it installed?')
  end
  if #text > pockagent.MAX_LINK_TEXT then
    vim.fn.setreg(settings.register, text, 'c')
    pockagent.open_link(pockagent.ask_link('', { model = settings.model, folder = folder }), on_error)
    reference.notify(
      'that was too long for a pockagent link, so it was copied. Paste it into pockagent.',
      vim.log.levels.INFO
    )
    return
  end
  pockagent.open_link(pockagent.ask_link(text, { model = settings.model, folder = folder }), on_error)
end

--- Opens a new pockagent chat with a reference to the selection (or file, or explorer entries) in it.
---@param opts? { selection?: agentpath.Selection, range?: { line1: integer, line2: integer } }
function M.send(opts)
  opts = opts or {}
  local built, scope = build({ selection = opts.selection, range = opts.range, target = 'link' })
  if built and scope then
    open_in_pockagent(built, scope)
  end
end

--- The first line of a single reference, or how many there are.
local function label_for(references)
  return #references == 1 and vim.split(references[1], '\n', { plain = true })[1] or (#references .. ' references')
end

---@param question string
---@param built agentpath.Built
local function start_panel(question, built)
  require('agentpath.panel').start(
    question,
    { label = label_for(built.references), text = table.concat(built.references, built.separator) },
    pockagent_settings()
  )
end

--- Asks pockagent about the selected code, with the reply in a split beside it.
---@param opts? { question?: string, selection?: agentpath.Selection, range?: { line1: integer, line2: integer } }
function M.ask(opts)
  opts = opts or {}
  local built = build({
    selection = opts.selection,
    range = opts.range,
    target = 'ask',
    force_snippet = true,
    files = false,
  })
  if not built then
    return
  end
  if opts.question then
    return start_panel(opts.question, built)
  end
  vim.ui.input({ prompt = ('Ask pockagent about %s: '):format(label_for(built.references)) }, function(question)
    if question then
      start_panel(vim.trim(question), built)
    end
  end)
end

--- Whole lines covering the errors and warnings on the cursor's line, or nil without any.
---@return agentpath.Selection?
local function problem_selection()
  local line = vim.api.nvim_win_get_cursor(0)[1] - 1
  local first, last
  for _, d in ipairs(vim.diagnostic.get(0, { severity = { min = vim.diagnostic.severity.WARN } })) do
    local end_lnum = d.end_lnum or d.lnum
    -- A range ending at column 0 of a later line doesn't cover that line.
    if (d.end_col or d.col) == 0 and end_lnum > d.lnum then
      end_lnum = end_lnum - 1
    end
    if d.lnum <= line and end_lnum >= line then
      first = math.min(first or d.lnum, d.lnum)
      last = math.max(last or end_lnum, end_lnum)
    end
  end
  if not first then
    reference.notify('there are no errors or warnings on this line.', vim.log.levels.INFO)
    return nil
  end
  return { first = first + 1, last = math.min(last + 1, vim.api.nvim_buf_line_count(0)) }
end

--- Asks pockagent what's wrong on the cursor's line, with the code and the problems on those lines.
function M.ask_problem()
  local selection = problem_selection()
  if not selection then
    return
  end
  local built = build({
    selection = selection,
    target = 'ask',
    force_snippet = true,
    force_diagnostics = true,
    files = false,
  })
  if built then
    start_panel(config.options.pockagent.problem_question, built)
  end
end

--- The same as `ask_problem`, in a new pockagent chat.
function M.send_problem()
  local selection = problem_selection()
  if not selection then
    return
  end
  local built, scope = build({ selection = selection, target = 'link', force_diagnostics = true, files = false })
  if built and scope then
    open_in_pockagent(built, scope)
  end
end

M.subcommands = {
  copy = function(range)
    M.copy({ range = range })
  end,
  copy_code = function(range)
    M.copy_with_code({ range = range })
  end,
  send = function(range)
    M.send({ range = range })
  end,
  ask = function(range, args)
    M.ask({ range = range, question = #args > 0 and table.concat(args, ' ') or nil })
  end,
  ask_problem = function()
    M.ask_problem()
  end,
  send_problem = function()
    M.send_problem()
  end,
}

--- `:AgentPath [subcommand] [args]`
---@param opts vim.api.keyset.create_user_command.command_args
function M.command(opts)
  local args = vim.deepcopy(opts.fargs)
  local name = table.remove(args, 1) or 'copy'
  local subcommand = M.subcommands[name]
  if not subcommand then
    reference.notify(('there’s no :AgentPath %s.'):format(name), vim.log.levels.ERROR)
    return
  end
  subcommand(opts.range > 0 and { line1 = opts.line1, line2 = opts.line2 } or nil, args)
end

return M
