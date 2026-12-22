local M = {}

function M.check()
  local health = vim.health
  local config = require('agentpath.config')
  local options = config.options

  health.start('agentpath')
  if vim.fn.has('nvim-0.10') == 1 then
    health.ok('Neovim ' .. tostring(vim.version()))
  else
    health.error('Agent Path needs Neovim 0.10 or later.')
  end

  local register = options.register
  if register == '+' or register == '*' then
    if vim.fn.has('clipboard') == 1 then
      health.ok(('Copies to the %s register, which reaches the system clipboard.'):format(register))
    else
      health.warn(
        'No clipboard tool found, so references go to the unnamed register.',
        { 'See :help clipboard for the tools Neovim uses (pbcopy, wl-copy, xclip, win32yank…).' }
      )
    end
  else
    health.ok(('Copies to the %s register.'):format(register))
  end

  if vim.fn.executable('git') == 1 then
    health.ok('git is installed, for {branch}, {commit}, {permalink} and {diff}.')
  else
    health.warn('git isn’t on PATH, so git info, permalinks and diffs are left out.')
  end

  health.start('agentpath: pockagent')
  local pockagent = require('agentpath.pockagent')
  local command = options.pockagent.command
  if not pockagent.installed(command) then
    health.info('pockagent isn’t installed. It’s optional: https://pockagent.com')
    return
  end
  health.ok('pockagent is installed, for :AgentPath send.')
  local socket, err = pockagent.find_socket(command)
  if socket then
    health.ok('Its command-line tool is on, for :AgentPath ask.')
  else
    health.warn(
      err or 'Its command-line tool is off.',
      { 'Set pockagent.command if it’s somewhere other than ' .. command }
    )
  end
end

return M
