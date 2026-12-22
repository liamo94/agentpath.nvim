-- pockagent (https://pockagent.com) is a macOS menu bar app for asking models. This writes what it
-- reads: `@path:14-16` mentions, `pockagent://` links, and requests to its command-line tool's socket.

local M = {}

--- pockagent cuts the text of a link off past this many characters.
M.MAX_LINK_TEXT = 20000

--- A reference as pockagent's composer reads it: `@src/app.ts:14-16`, or `@"docs/my notes.md:3"`
--- when the path has a space (the lines go inside the quotes). pockagent only spots an unquoted
--- mention with a `/` in it, or a file name with lines after it, so a bare `@README.md` is `@./README.md`.
---@param path string
---@param range? agentpath.Range
function M.mention(path, range)
  local lines = ''
  if range then
    lines = ':' .. (range.first == range.last and range.first or (range.first .. '-' .. range.last))
  end
  if path:find('%s') then
    return ('@"%s%s"'):format(path, lines)
  end
  local spotted = path:find('[/\\]') or vim.startswith(path, '~') or lines ~= ''
  return '@' .. (spotted and path or './' .. path) .. lines
end

--- Form encoding with `%20` for spaces, since a `+` could be read either way.
local function encode(s)
  return (s:gsub('[^%w%*%-%._]', function(c)
    return ('%%%02X'):format(c:byte())
  end))
end

--- `pockagent://ask?q=…`: a new chat with the text in its composer. pockagent never sends it by itself.
---@param text string
---@param opts? { folder?: string, model?: string }
function M.ask_link(text, opts)
  opts = opts or {}
  local params = { 'q=' .. encode(text) }
  if opts.model and opts.model ~= '' then
    table.insert(params, 'model=' .. encode(opts.model))
  end
  if opts.folder and opts.folder ~= '' then
    table.insert(params, 'folder=' .. encode(opts.folder))
  end
  return 'pockagent://ask?' .. table.concat(params, '&')
end

--- `pockagent://chat/<id>`: opens that chat.
function M.chat_link(id)
  return 'pockagent://chat/' .. encode(id)
end

--- The socket named in the `pockagent` script that Settings → General → Command-line tool
--- installs: `POCKAGENT_SOCKET='…' … exec …`, with shell quoting undone.
---@param script string
---@return string?
function M.socket_from_script(script)
  local at = select(2, script:find("POCKAGENT_SOCKET='", 1, true))
  if not at then
    return nil
  end
  local out, i = {}, at + 1
  while i <= #script do
    local c = script:sub(i, i)
    if c == "'" then
      if script:sub(i, i + 3) == "'\\''" then
        table.insert(out, "'")
        i = i + 4
      else
        return table.concat(out)
      end
    else
      table.insert(out, c)
      i = i + 1
    end
  end
  return nil
end

M.NOT_RUNNING =
  'pockagent isn’t running, or its command-line tool is off. Turn it on in pockagent: Settings → General → Command-line tool.'

--- The socket from the installed command, or nil and why not.
---@param command string
---@return string?, string?
function M.find_socket(command)
  local file = io.open(vim.fs.normalize(command), 'r')
  local script = file and file:read('*a')
  if file then
    file:close()
  end
  local socket = script and M.socket_from_script(script)
  if not socket then
    return nil, M.NOT_RUNNING
  end
  return socket
end

--- Splits what the socket sends into JSON lines, keeping a partial line for the next chunk.
function M.line_reader()
  local buffer = ''
  return function(chunk)
    buffer = buffer .. chunk
    local lines = {}
    while true do
      local at = buffer:find('\n', 1, true)
      if not at then
        break
      end
      local line = vim.trim(buffer:sub(1, at - 1))
      buffer = buffer:sub(at + 1)
      if line ~= '' then
        table.insert(lines, vim.json.decode(line, { luanil = { object = true, array = true } }))
      end
    end
    return lines
  end
end

---@class agentpath.AskHandlers
---@field on_chat fun(id: string)
---@field on_text fun(text: string)
---@field on_waiting fun(tool: string) A tool is waiting for the user to allow it in pockagent.
---@field on_done fun(err?: string, cost?: number) Called once, on the main loop.

--- Asks pockagent over its socket, as `pockagent ask` does: one JSON request line, then JSON lines
--- back with the chat, the reply as it's written, and the end. Handlers run on the main loop.
--- Returns a function that stops the reply.
---@param socket string
---@param request table
---@param handlers agentpath.AskHandlers
---@return fun()
function M.ask(socket, request, handlers)
  local pipe = assert(vim.uv.new_pipe(false))
  local read = M.line_reader()
  local settled = false
  -- Stopped by us: callbacks already queued for the main loop are dropped, so a stopped reply
  -- can't write into the panel or hand over its chat after a new one starts.
  local stopped = false

  local function emit(handler, value)
    vim.schedule(function()
      if not stopped then
        handler(value)
      end
    end)
  end

  local function finish(err, cost)
    if settled then
      return
    end
    settled = true
    if not pipe:is_closing() then
      pipe:close()
    end
    vim.schedule(function()
      handlers.on_done(err, cost)
    end)
  end

  pipe:connect(socket, function(connect_err)
    if connect_err then
      local missing = connect_err:find('ENOENT') or connect_err:find('ECONNREFUSED')
      return finish(missing and M.NOT_RUNNING or connect_err)
    end
    pipe:write(vim.json.encode(request) .. '\n')
    pipe:read_start(function(read_err, chunk)
      if settled then
        return
      end
      if read_err then
        return finish(read_err)
      end
      if not chunk then
        return finish('pockagent closed the connection before the reply finished.')
      end
      local ok, lines = pcall(read, chunk)
      if not ok then
        return finish('pockagent sent something Agent Path doesn’t understand. Is it up to date?')
      end
      for _, line in ipairs(lines) do
        if line.type == 'chat' then
          emit(handlers.on_chat, line.id)
        elseif line.type == 'text' then
          emit(handlers.on_text, line.text)
        elseif line.type == 'waiting' then
          emit(handlers.on_waiting, line.tool)
        elseif line.type == 'error' then
          return finish(line.message or 'pockagent couldn’t answer.')
        elseif line.type == 'done' then
          return finish(nil, line.usage and line.usage.cost or nil)
        end
      end
    end)
  end)

  return function()
    if not settled then
      stopped = true
    end
    finish('Stopped.')
  end
end

--- Opens a pockagent:// link with macOS's `open`, by its full path so nothing on PATH stands in for it.
---@param link string
---@param on_error? fun()
function M.open_link(link, on_error)
  local ok = pcall(vim.system, { '/usr/bin/open', link }, {}, function(result)
    if result.code ~= 0 and on_error then
      vim.schedule(on_error)
    end
  end)
  if not ok and on_error then
    on_error()
  end
end

--- Whether pockagent looks installed: the app, or its command-line tool.
---@param command string
function M.installed(command)
  if vim.fn.has('mac') == 0 then
    return false
  end
  for _, path in ipairs({ '/Applications/pockagent.app', '~/Applications/pockagent.app', command }) do
    if vim.uv.fs_stat(vim.fs.normalize(path)) then
      return true
    end
  end
  return false
end

return M
