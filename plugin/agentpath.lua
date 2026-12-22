if vim.g.loaded_agentpath then
  return
end
vim.g.loaded_agentpath = true

vim.api.nvim_create_user_command('AgentPath', function(opts)
  require('agentpath').command(opts)
end, {
  nargs = '*',
  range = true,
  desc = 'Copy an @file reference for an AI coding agent',
  complete = function(arg_lead, line)
    if line:match('^%S*AgentPath%s+%S+%s') then
      return {}
    end
    return vim.tbl_filter(function(name)
      return vim.startswith(name, arg_lead)
    end, vim.tbl_keys(require('agentpath').subcommands))
  end,
})

local function plug(name, modes, fn, opts)
  vim.keymap.set(modes, '<Plug>(agentpath-' .. name .. ')', fn, vim.tbl_extend('force', { silent = true }, opts or {}))
end

plug('copy', { 'n', 'x' }, function()
  require('agentpath').copy()
end)
plug('copy-code', { 'n', 'x' }, function()
  require('agentpath').copy_with_code()
end)
plug('operator', 'n', function()
  return require('agentpath').operator(false)
end, { expr = true })
plug('operator-code', 'n', function()
  return require('agentpath').operator(true)
end, { expr = true })
plug('send', { 'n', 'x' }, function()
  require('agentpath').send()
end)
plug('ask', { 'n', 'x' }, function()
  require('agentpath').ask()
end)
plug('ask-problem', 'n', function()
  require('agentpath').ask_problem()
end)
plug('send-problem', 'n', function()
  require('agentpath').send_problem()
end)
