-- Runs every tests/*_spec.lua in a headless Neovim: nvim --headless -u NONE -l tests/run.lua
local root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p')))
vim.opt.runtimepath:prepend(root)
vim.cmd('filetype on')
vim.cmd.runtime('plugin/agentpath.lua')
-- Keep "Copied …" messages out of the test output.
vim.api.nvim_echo = function() end

local passed, failed = 0, 0
local current = ''

_G.describe = function(name, fn)
  local outer = current
  current = outer == '' and name or (outer .. ' ' .. name)
  fn()
  current = outer
end

_G.it = function(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    io.stdout:write(('FAIL %s %s\n%s\n\n'):format(current, name, err))
  end
end

_G.eq = function(expected, actual)
  if not vim.deep_equal(expected, actual) then
    error(('expected %s\n     got %s'):format(vim.inspect(expected), vim.inspect(actual)), 2)
  end
end

local filter = _G.arg and _G.arg[1]
for _, file in ipairs(vim.fn.glob(root .. '/tests/*_spec.lua', false, true)) do
  if not filter or file:find(filter, 1, true) then
    dofile(file)
  end
end

io.stdout:write(('%d passed, %d failed\n'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
