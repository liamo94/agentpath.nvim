local agentpath = require('agentpath')
local config = require('agentpath.config')

local function git(dir, ...)
  local r = vim.system({ 'git', ... }, { cwd = dir, text = true }):wait()
  assert(r.code == 0, r.stderr)
  return vim.trim(r.stdout)
end

-- A repository with a remote, a committed file, and a folder with a space in it.
local dir = vim.fn.tempname()
vim.fn.mkdir(dir .. '/src/my docs', 'p')
dir = vim.uv.fs_realpath(dir)
vim.fn.writefile({
  'local M = {}',
  '',
  'function M.is_expired(session)',
  '  local now = os.time()',
  '  return session.expires_at < now',
  'end',
  '',
  'return M',
}, dir .. '/src/session.lua')
vim.fn.writefile({ '# notes' }, dir .. '/src/my docs/release notes.md')
git(dir, 'init', '-q', '-b', 'main')
git(dir, '-c', 'user.name=t', '-c', 'user.email=t@t', 'add', '.')
git(dir, '-c', 'user.name=t', '-c', 'user.email=t@t', 'commit', '-q', '-m', 'init')
git(dir, 'remote', 'add', 'origin', 'git@github.com:me/app.git')
local commit = git(dir, 'rev-parse', 'HEAD')
vim.cmd.cd(dir)

local function setup(opts)
  config.setup(vim.tbl_deep_extend('force', { register = 'a' }, opts or {}))
end

local function copied()
  return vim.fn.getreg('a')
end

local function open(path)
  vim.cmd('silent! %bwipeout!')
  vim.cmd.edit(path)
end

describe('copy', function()
  it('references the file with nothing selected', function()
    setup()
    open('src/session.lua')
    agentpath.copy()
    eq('@src/session.lua', copied())
  end)

  it('references the cursor line when empty_selection is line', function()
    setup({ empty_selection = 'line' })
    open('src/session.lua')
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    agentpath.copy()
    eq('@src/session.lua line 4', copied())
  end)

  it('references a visual selection, linewise or charwise', function()
    setup()
    open('src/session.lua')
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    vim.keymap.set('x', '<F4>', '<Plug>(agentpath-copy)')
    vim.api.nvim_feedkeys('Vjj' .. vim.keycode('<F4>'), 'mx', false)
    eq('@src/session.lua lines 3-5', copied())
    eq('n', vim.fn.mode())
  end)

  it('references a range from the command line, with the selected text', function()
    setup({ format = { single_line = '@{path} line {line}: {selection}' } })
    open('src/session.lua')
    vim.api.nvim_win_set_cursor(0, { 5, 9 })
    vim.cmd('normal! v17l\27')
    vim.cmd("'<,'>AgentPath")
    eq('@src/session.lua line 5: session.expires_at', copied())
  end)

  it('takes a count of lines', function()
    setup()
    open('src/session.lua')
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    vim.keymap.set('n', '<F2>', '<Plug>(agentpath-copy)')
    vim.api.nvim_feedkeys('3' .. vim.keycode('<F2>'), 'mx', false)
    eq('@src/session.lua lines 3-5', copied())
  end)

  it('copies lines a motion covers with the operator', function()
    setup()
    open('src/session.lua')
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    vim.keymap.set('n', '<F3>', '<Plug>(agentpath-operator)')
    vim.api.nvim_feedkeys(vim.keycode('<F3>') .. 'ip', 'mx', false)
    eq('@src/session.lua lines 3-6', copied())
  end)

  it('adds the code under the reference', function()
    setup()
    open('src/session.lua')
    agentpath.copy_with_code({ selection = { first = 4, last = 5 } })
    eq('@src/session.lua lines 4-5\n```lua\n  local now = os.time()\n  return session.expires_at < now\n```', copied())
  end)

  it('caps the code at max_lines', function()
    setup({ snippet = { max_lines = 1 } })
    open('src/session.lua')
    agentpath.copy_with_code({ selection = { first = 4, last = 5 } })
    eq('@src/session.lua lines 4-5\n```lua\n  local now = os.time()\n... (1 more line)\n```', copied())
  end)

  it('quotes a path with a space, or writes it absolute', function()
    setup()
    open('src/my docs/release notes.md')
    agentpath.copy({ selection = { first = 1, last = 1 } })
    eq('@"src/my docs/release notes.md" line 1', copied())
    setup({ path_style = 'absolute', path_quoting = 'never' })
    agentpath.copy()
    eq('@' .. dir .. '/src/my docs/release notes.md', copied())
  end)

  it('finds the enclosing function with treesitter', function()
    setup({ symbol = { include = true } })
    open('src/session.lua')
    agentpath.copy({ selection = { first = 4, last = 5 } })
    eq('@src/session.lua lines 4-5 (in M.is_expired)', copied())
    agentpath.copy({ selection = { first = 1, last = 1 } })
    eq('@src/session.lua line 1', copied())
  end)

  it('adds git info and a permalink', function()
    setup({ git = { include = true }, permalink = { include = true } })
    open('src/session.lua')
    agentpath.copy({ selection = { first = 4, last = 5 } })
    eq(
      ('@src/session.lua lines 4-5 (branch: main, commit: %s)\nhttps://github.com/me/app/blob/%s/src/session.lua#L4-L5'):format(
        commit:sub(1, 7),
        commit
      ),
      copied()
    )
  end)

  it('adds uncommitted changes that touch the selection', function()
    setup({ diff = { include = true }, unsaved_files = 'save' })
    open('src/session.lua')
    vim.api.nvim_buf_set_lines(0, 3, 4, false, { '  local now = os.time() + 1' })
    agentpath.copy({ selection = { first = 4, last = 4 } })
    eq(false, vim.bo.modified)
    local out = copied()
    assert(out:find('^@src/session.lua line 4\nUncommitted changes:\n```diff\n%-%-%- a/src/session.lua'), out)
    assert(out:find('\n%+  local now = os.time%(%) %+ 1\n'), out)
    agentpath.copy({ selection = { first = 8, last = 8 } })
    eq('@src/session.lua line 8', copied())
    git(dir, 'checkout', '--', 'src/session.lua')
  end)

  it('adds errors and warnings on the selected lines', function()
    setup({ diagnostics = { include = true } })
    open('src/session.lua')
    local ns = vim.api.nvim_create_namespace('test')
    vim.diagnostic.set(ns, 0, {
      {
        lnum = 4,
        col = 2,
        end_lnum = 4,
        end_col = 8,
        severity = vim.diagnostic.severity.ERROR,
        message = 'Bad compare.',
        source = 'Lua Diagnostics.',
        code = 'compare',
      },
      { lnum = 0, col = 0, severity = vim.diagnostic.severity.HINT, message = 'A hint.' },
    })
    agentpath.copy({ selection = { first = 4, last = 5 } })
    eq('@src/session.lua lines 4-5\nProblems:\n- line 5, error Lua Diagnostics(compare): Bad compare.', copied())
    agentpath.copy({ selection = { first = 1, last = 1 } })
    eq('@src/session.lua line 1', copied())
    vim.diagnostic.reset(ns)
  end)

  it('writes pockagent mentions under the preset, unless a template is set', function()
    setup({ preset = 'pockagent' })
    open('src/session.lua')
    agentpath.copy({ selection = { first = 4, last = 5 } })
    eq('@src/session.lua:4-5', copied())
    agentpath.copy()
    eq('@src/session.lua', copied())
    setup({ preset = 'pockagent', format = { multi_line = '{path}#L{start}-{end}' } })
    agentpath.copy({ selection = { first = 4, last = 5 } })
    eq('src/session.lua#L4-5', copied())
  end)

  it('takes problems from the file itself, not a buffer whose name contains its path', function()
    setup({ diagnostics = { include = true } })
    vim.cmd('silent! %bwipeout!')
    vim.fn.writefile({ 'x' }, dir .. '/src/session.lua.orig')
    vim.cmd.edit('src/session.lua.orig')
    local ns = vim.api.nvim_create_namespace('test-orig')
    vim.diagnostic.set(
      ns,
      0,
      { { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = 'Wrong file.' } }
    )
    local built = require('agentpath.reference').for_paths({ dir .. '/src/session.lua' })
    eq({ '@src/session.lua' }, built.references)
    vim.diagnostic.reset(ns)
    vim.cmd('silent! %bwipeout!')
    os.remove(dir .. '/src/session.lua.orig')
  end)

  it('saves first, and warns when told not to', function()
    setup({ unsaved_files = 'warn' })
    open('src/session.lua')
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { '-- new' })
    local warned
    local notify = vim.notify
    vim.notify = function(msg)
      warned = msg
    end
    agentpath.copy()
    vim.notify = notify
    eq(true, vim.bo.modified)
    eq('Agent Path: session.lua has unsaved changes, so agents will read an older version.', warned)
    vim.cmd('silent! edit!')
  end)

  it('references folders and the root from a directory buffer', function()
    setup()
    vim.cmd('silent! %bwipeout!')
    eq(1, vim.fn.isdirectory(dir .. '/src'))
    local built = require('agentpath.reference').for_paths({ dir .. '/src', dir, dir .. '/src/session.lua' })
    eq({ '@src/', '@./', '@src/session.lua' }, built.references)
  end)

  it('uses root markers instead of the working directory', function()
    setup({ root = { 'session.lua' } })
    open('src/session.lua')
    agentpath.copy()
    eq('@session.lua', copied())
  end)

  it('refuses a buffer that is not a file', function()
    setup()
    vim.cmd('silent! %bwipeout!')
    vim.fn.setreg('a', 'untouched')
    local notify = vim.notify
    vim.notify = function() end
    agentpath.copy()
    vim.notify = notify
    eq('untouched', copied())
  end)
end)

describe('pockagent links', function()
  it('sends absolute mentions without the code, linked to the root', function()
    setup({ snippet = { include = true } })
    open('src/session.lua')
    local opened
    local pockagent = require('agentpath.pockagent')
    local open_link = pockagent.open_link
    pockagent.open_link = function(link)
      opened = link
    end
    agentpath.send({ selection = { first = 4, last = 5 } })
    pockagent.open_link = open_link
    local expected = pockagent.ask_link('@' .. dir .. '/src/session.lua:4-5\n\n', { folder = dir })
    eq(expected, opened)
  end)
end)
