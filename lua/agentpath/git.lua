local M = {}

local TIMEOUT_MS = 3000

---@return string?
local function run(args, cwd)
  local ok, result = pcall(function()
    return vim.system(vim.list_extend({ 'git' }, args), { cwd = cwd, text = true }):wait(TIMEOUT_MS)
  end)
  if not ok or result.code ~= 0 then
    return nil
  end
  return result.stdout
end

---@return string?
local function run_line(args, cwd)
  local out = run(args, cwd)
  return out and vim.trim(out) or nil
end

---@class agentpath.GitContext
---@field root string
---@field branch string
---@field commit string
---@field short_commit string
---@field remote_url? string The upstream's remote, else `origin`, else the first remote.
---@field diff fun(path: string): string Working tree vs HEAD for one file.

--- Git info for a file or folder, or nil outside a repository (or without git).
---@param path string
---@param directory boolean
---@return agentpath.GitContext?
function M.context(path, directory)
  local cwd = directory and path or vim.fs.dirname(path)
  local root = run_line({ 'rev-parse', '--show-toplevel' }, cwd)
  if not root or root == '' then
    return nil
  end
  local commit = run_line({ 'rev-parse', '--verify', '-q', 'HEAD' }, cwd) or ''
  local branch = run_line({ 'symbolic-ref', '--short', '-q', 'HEAD' }, cwd)

  local remotes = vim.split(run_line({ 'remote' }, cwd) or '', '\n', { trimempty = true })
  local upstream = branch and run_line({ 'config', 'branch.' .. branch .. '.remote' }, cwd)
  local remote = remotes[1]
  if upstream and vim.list_contains(remotes, upstream) then
    remote = upstream
  elseif vim.list_contains(remotes, 'origin') then
    remote = 'origin'
  end

  return {
    root = root,
    branch = branch or 'detached',
    commit = commit,
    short_commit = commit:sub(1, 7),
    remote_url = remote and run_line({ 'remote', 'get-url', remote }, cwd) or nil,
    diff = function(file)
      if commit == '' then
        return ''
      end
      return run({ 'diff', '--no-color', '--no-ext-diff', 'HEAD', '--', file }, root) or ''
    end,
  }
end

--- The path inside the repository, with forward slashes, or nil if it's outside.
---@param root string
---@param path string
---@return string?
function M.repo_path(root, path)
  local function inside(r, p)
    if p == r then
      return ''
    end
    local prefix = r:sub(-1) == '/' and r or r .. '/'
    return vim.startswith(p, prefix) and p:sub(#prefix + 1) or nil
  end
  local relative = inside(root, path)
  if not relative then
    -- Git reports the resolved root, but the file may have been opened through a symlink.
    local real_root, real_path = vim.uv.fs_realpath(root), vim.uv.fs_realpath(path)
    relative = real_root and real_path and inside(real_root, real_path) or nil
  end
  return relative
end

return M
