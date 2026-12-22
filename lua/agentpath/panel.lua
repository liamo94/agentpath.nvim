-- Ask pockagent without leaving the editor: the reply streams into a split beside the code, and
-- follow-ups carry on the same chat, which is in pockagent's history like any other.

local pockagent = require('agentpath.pockagent')

local M = {}

---@class agentpath.Turn
---@field question string
---@field label? string
---@field reply string
---@field status 'asking'|'waiting'|'done'|'stopped'|'failed'
---@field note? string

---@class agentpath.AskSettings
---@field command string
---@field model string

local state = {
  ---@type integer?
  buf = nil,
  ---@type agentpath.Turn[]
  turns = {},
  ---@type string?
  chat = nil,
  ---@type fun()?
  stop = nil,
  ---@type agentpath.AskSettings?
  settings = nil,
  render_pending = false,
}

--- How often a streaming reply is drawn again, in milliseconds.
local RENDER_EVERY = 80

local WINBAR = ' pockagent%=i follow up  <C-c> stop  gy copy reply  go open in pockagent  q close '

local function render()
  local buf = state.buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local lines = {}
  local function add(text)
    vim.list_extend(lines, vim.split(text, '\n', { plain = true }))
  end
  for i, turn in ipairs(state.turns) do
    if i > 1 then
      add('')
      add('---')
      add('')
    end
    if turn.label then
      add('`' .. turn.label .. '`')
      add('')
    end
    add('> ' .. (turn.question ~= '' and turn.question or 'About this code'):gsub('\n', '\n> '))
    add('')
    if turn.reply ~= '' then
      add(turn.reply)
    end
    local note = turn.note or (turn.status == 'asking' and 'Asking pockagent…' or nil)
    if note then
      if turn.reply ~= '' then
        add('')
      end
      add('_' .. note .. '_')
    end
  end

  local old_count = vim.api.nvim_buf_line_count(buf)
  local following = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    following[win] = vim.api.nvim_win_get_cursor(win)[1] >= old_count
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  for win, follow in pairs(following) do
    if follow then
      vim.api.nvim_win_set_cursor(win, { #lines, 0 })
    end
  end
end

--- Stops the reply being written, if there is one.
local function stop_current()
  local stop = state.stop
  state.stop = nil
  if stop then
    stop()
  end
end

local function schedule_render()
  if state.render_pending then
    return
  end
  state.render_pending = true
  vim.defer_fn(function()
    state.render_pending = false
    render()
  end, RENDER_EVERY)
end

---@param question string
---@param context? { label: string, text: string }
local function ask(question, context)
  stop_current()
  ---@type agentpath.Turn
  local turn = { question = question, label = context and context.label, reply = '', status = 'asking' }
  table.insert(state.turns, turn)
  schedule_render()

  local settings = assert(state.settings)
  local socket, err = pockagent.find_socket(settings.command)
  if not socket then
    turn.status, turn.note = 'failed', err
    return schedule_render()
  end

  local stop
  stop = pockagent.ask(socket, {
    command = 'ask',
    text = question,
    piped = context and context.text or nil,
    model = settings.model ~= '' and settings.model or nil,
    chat = state.chat,
  }, {
    on_chat = function(id)
      state.chat = id
    end,
    on_text = function(text)
      turn.reply = turn.reply .. text
      turn.status, turn.note = 'asking', nil
      schedule_render()
    end,
    on_waiting = function(tool)
      turn.status, turn.note = 'waiting', 'Waiting for you in pockagent: ' .. tool
      schedule_render()
    end,
    on_done = function(done_err, cost)
      if state.stop == stop then
        state.stop = nil
      end
      if done_err == 'Stopped.' then
        turn.status, turn.note = 'stopped', 'Stopped.'
      elseif done_err then
        turn.status, turn.note = 'failed', done_err
      else
        turn.status = 'done'
        turn.note = (cost and cost > 0) and ('$%.4f'):format(cost) or nil
      end
      schedule_render()
    end,
  })
  state.stop = stop
end

local function follow_up()
  -- One reply at a time: before pockagent names the chat, a follow-up would start a new one without the code.
  if state.stop then
    vim.notify('Agent Path: pockagent is still replying. Press <C-c> to stop it.', vim.log.levels.INFO)
    return
  end
  vim.ui.input({ prompt = 'Follow up: ' }, function(text)
    if text and vim.trim(text) ~= '' then
      ask(vim.trim(text))
    end
  end)
end

local function copy_reply()
  for i = #state.turns, 1, -1 do
    local reply = state.turns[i].reply
    if reply ~= '' then
      vim.fn.setreg(require('agentpath.config').register(), reply, 'c')
      vim.api.nvim_echo({ { 'Copied pockagent’s reply' } }, false, {})
      return
    end
  end
end

local function open_in_pockagent()
  pockagent.open_link(state.chat and pockagent.chat_link(state.chat) or 'pockagent://ask', function()
    vim.notify('Agent Path: couldn’t open pockagent. Is it installed?', vim.log.levels.WARN)
  end)
end

local function ensure_buffer()
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    return state.buf
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, 'pockagent://chat')
  vim.bo[buf].filetype = 'markdown'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].modifiable = false
  local function map(lhs, rhs, desc)
    vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, desc = desc })
  end
  for _, lhs in ipairs({ 'i', 'a', 'o', '<CR>' }) do
    map(lhs, follow_up, 'Follow up')
  end
  map('<C-c>', stop_current, 'Stop the reply')
  map('gy', copy_reply, 'Copy the reply')
  map('go', open_in_pockagent, 'Open the chat in pockagent')
  map('q', function()
    -- The last window can't close, so it goes back to the buffer before instead.
    if not pcall(vim.cmd.close) then
      pcall(vim.cmd.buffer, '#')
    end
  end, 'Close')
  vim.api.nvim_create_autocmd('BufWipeout', {
    buffer = buf,
    callback = function()
      stop_current()
      state.buf = nil
    end,
  })
  state.buf = buf
  return buf
end

--- Shows the panel to the right of the editor, keeping the cursor where it is.
local function show(buf)
  if #vim.fn.win_findbuf(buf) > 0 then
    return
  end
  local from = vim.api.nvim_get_current_win()
  local win = vim.api.nvim_open_win(buf, false, {
    split = 'right',
    win = -1,
    width = math.max(50, math.floor(vim.o.columns * 0.4)),
  })
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = 'no'
  vim.wo[win].conceallevel = 2
  vim.wo[win].winbar = WINBAR
  vim.wo[win].winfixwidth = true
  if vim.api.nvim_win_is_valid(from) then
    vim.api.nvim_set_current_win(from)
  end
end

--- Starts a new chat in the panel, opening it beside the editor if it isn't open.
---@param question string
---@param context { label: string, text: string }
---@param settings agentpath.AskSettings
function M.start(question, context, settings)
  stop_current()
  state.settings = settings
  state.turns = {}
  state.chat = nil
  show(ensure_buffer())
  ask(question, context)
end

return M
