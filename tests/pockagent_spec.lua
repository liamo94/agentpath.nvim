local pockagent = require('agentpath.pockagent')

describe('mention', function()
  it('writes lines after a colon, with a dash for a range', function()
    eq('@src/app.ts:14-16', pockagent.mention('src/app.ts', { first = 14, last = 16 }))
    eq('@src/app.ts:14', pockagent.mention('src/app.ts', { first = 14, last = 14 }))
    eq('@/Users/me/app/x.py:3-9', pockagent.mention('/Users/me/app/x.py', { first = 3, last = 9 }))
  end)

  it('puts the lines inside the quotes of a path with a space', function()
    eq('@"docs/release notes.md:3-8"', pockagent.mention('docs/release notes.md', { first = 3, last = 8 }))
    eq('@"docs/release notes.md"', pockagent.mention('docs/release notes.md'))
  end)

  it('makes a bare file name without lines one pockagent spots', function()
    eq('@./README.md', pockagent.mention('README.md'))
    eq('@README.md:1-2', pockagent.mention('README.md', { first = 1, last = 2 }))
    eq('@src/auth/', pockagent.mention('src/auth/'))
    eq('@./', pockagent.mention('./'))
  end)
end)

local function decode(s)
  return (s:gsub('%%(%x%x)', function(h)
    return string.char(tonumber(h, 16))
  end))
end

describe('ask_link', function()
  it('encodes the text so pockagent reads it back exactly', function()
    local text = '@src/a b.ts:1-2\nWhy is a + b & c 100%?'
    local link = pockagent.ask_link(text, { folder = '/Users/me/my app', model = 'anthropic/claude-sonnet-5-5' })
    assert(vim.startswith(link, 'pockagent://ask?'))
    assert(not link:find('[ +]'), link)
    local params = {}
    for key, value in link:sub(#'pockagent://ask?' + 1):gmatch('([^&=]+)=([^&]*)') do
      params[key] = decode(value)
    end
    eq(text, params.q)
    eq('/Users/me/my app', params.folder)
    eq('anthropic/claude-sonnet-5-5', params.model)
  end)

  it('leaves out what is not given', function()
    eq('pockagent://ask?q=hi', pockagent.ask_link('hi'))
  end)

  it('links a chat', function()
    eq('pockagent://chat/abc-123', pockagent.chat_link('abc-123'))
  end)
end)

describe('socket_from_script', function()
  it('reads the socket from the installed command, undoing shell quoting', function()
    local script = table.concat({
      '#!/bin/sh',
      "POCKAGENT_SOCKET='/var/folders/x/it'\\''s.sock' ELECTRON_RUN_AS_NODE=1 exec '/Applications/pockagent.app/node' 'cli.js' \"$@\"",
    }, '\n')
    eq("/var/folders/x/it's.sock", pockagent.socket_from_script(script))
    eq(nil, pockagent.socket_from_script('#!/bin/sh\necho hi'))
  end)
end)

describe('line_reader', function()
  it('waits for whole lines across chunks', function()
    local read = pockagent.line_reader()
    eq({ { type = 'chat', id = 'a' } }, read('{"type":"chat","id":"a"}\n{"type":"te'))
    eq({ { type = 'text', text = 'hi' } }, read('xt","text":"hi"}\n'))
  end)
end)

--- Stands in for pockagent's app: reads one request line, answers as its socket does.
local function fake_server(path, lines, keep_open)
  local received
  local server = assert(vim.uv.new_pipe(false))
  assert(server:bind(path))
  server:listen(8, function()
    local client = assert(vim.uv.new_pipe(false))
    server:accept(client)
    local read = ''
    client:read_start(function(_, chunk)
      if not chunk then
        return client:close()
      end
      read = read .. chunk
      if not read:find('\n') then
        return
      end
      received = vim.json.decode(read:sub(1, read:find('\n') - 1))
      local all = table.concat(vim.tbl_map(function(l)
        return vim.json.encode(l) .. '\n'
      end, lines))
      -- Split mid-line, as a socket may.
      client:write(all:sub(1, 20))
      vim.defer_fn(function()
        client:write(all:sub(21), function()
          if not keep_open then
            client:close()
          end
        end)
      end, 5)
    end)
  end)
  return server, function()
    return received
  end
end

describe('ask', function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local socket = dir .. '/s.sock'
  local server, received = fake_server(socket, {
    { type = 'chat', id = 'chat-1' },
    { type = 'text', text = 'Hel' },
    { type = 'text', text = 'lo' },
    { type = 'done', usage = { inputTokens = 1, outputTokens = 2, cost = 0.01 } },
  })

  it('sends the request and streams the reply', function()
    local chat, text, done, result = '', '', false, nil
    pockagent.ask(socket, { command = 'ask', text = 'Why?', piped = '@a.ts:1-2' }, {
      on_chat = function(id)
        chat = id
      end,
      on_text = function(t)
        text = text .. t
      end,
      on_waiting = function() end,
      on_done = function(err, cost)
        done, result = true, { err = err, cost = cost }
      end,
    })
    assert(
      vim.wait(2000, function()
        return done
      end),
      'no reply'
    )
    eq({ command = 'ask', text = 'Why?', piped = '@a.ts:1-2' }, received())
    eq('chat-1', chat)
    eq('Hello', text)
    eq({ cost = 0.01 }, result)
  end)

  it('drops what was already on its way once stopped', function()
    -- A reply still being written: the connection stays open with no `done`.
    local open_socket = dir .. '/open.sock'
    local open_server = fake_server(open_socket, {
      { type = 'chat', id = 'chat-2' },
      { type = 'text', text = 'never shown' },
    }, true)
    local seen, err = {}, nil
    local stop
    stop = pockagent.ask(open_socket, { command = 'ask', text = 'Why?' }, {
      on_chat = function(id)
        table.insert(seen, id)
        -- The text from the same chunk is queued by now; stopping must drop it.
        stop()
      end,
      on_text = function(t)
        table.insert(seen, t)
      end,
      on_waiting = function() end,
      on_done = function(e)
        err = e
      end,
    })
    assert(vim.wait(2000, function()
      return err ~= nil
    end))
    vim.wait(50)
    eq('Stopped.', err)
    eq({ 'chat-2' }, seen)
    open_server:close()
  end)

  it('says pockagent is not running when there is no socket', function()
    local err
    pockagent.ask(dir .. '/missing.sock', { command = 'ask', text = 'x' }, {
      on_chat = function() end,
      on_text = function() end,
      on_waiting = function() end,
      on_done = function(e)
        err = e
      end,
    })
    assert(vim.wait(2000, function()
      return err ~= nil
    end))
    eq(pockagent.NOT_RUNNING, err)
  end)

  it('finds the socket from the command, or says the tool is off', function()
    local command = dir .. '/pockagent'
    vim.fn.writefile({ '#!/bin/sh', ('POCKAGENT_SOCKET=\'%s\' exec node cli.js "$@"'):format(socket) }, command)
    eq(socket, (pockagent.find_socket(command)))
    local missing, err = pockagent.find_socket(dir .. '/nope')
    eq(nil, missing)
    eq(pockagent.NOT_RUNNING, err)
  end)

  it('streams into the panel', function()
    local command = dir .. '/pockagent'
    require('agentpath.panel').start('Why?', { label = '@a.ts:1-2', text = '@a.ts:1-2' }, {
      command = command,
      model = '',
    })
    local buf = vim.fn.bufnr('pockagent://chat')
    assert(
      vim.wait(2000, function()
        return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n'):find('_%$0%.0100_') ~= nil
      end),
      'panel never finished'
    )
    eq({ '`@a.ts:1-2`', '', '> Why?', '', 'Hello', '', '_$0.0100_' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    eq(2, #vim.api.nvim_list_wins())
    vim.cmd('only')
  end)

  server:close()
end)
