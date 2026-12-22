local M = {}

--- `a/b.git/` and `a/b/` are both `a/b`.
local function trim_repo(path)
  path = path:gsub('/$', '')
  path = path:gsub('%.git$', '')
  return path
end

--- Turns a git remote (https, ssh:// or scp-style) into the repository's web URL.
---@param remote string
---@return string?
function M.web_url_for(remote)
  remote = vim.trim(remote)

  -- An http(s) port is part of the web address.
  local scheme, rest = remote:match('^(https?)://(.*)$')
  if scheme then
    local host, path = rest:gsub('^[^@/]+@', ''):match('^([^/]+)/(.+)$')
    path = path and trim_repo(path)
    if host and path ~= '' then
      return ('%s://%s/%s'):format(scheme, host, path)
    end
    return nil
  end

  -- An ssh port isn't.
  rest = remote:match('^ssh://(.*)$')
  if rest then
    local host, path = rest:gsub('^[^@/]+@', ''):match('^([^/:]+):?%d*/(.+)$')
    path = path and trim_repo(path)
    if host and path ~= '' then
      return ('https://%s/%s'):format(host, path)
    end
    return nil
  end

  -- user@host:owner/repo. The host must be longer than one character so Windows paths (C:\repo) don't match.
  local host, path = remote:gsub('^[^@/]+@', ''):match('^([^:/\\]+):(.+)$')
  if host and #host >= 2 and not vim.startswith(path, '//') and not path:find('\\', 1, true) then
    path = trim_repo(path)
    if path ~= '' then
      return ('https://%s/%s'):format(host, path)
    end
  end
  return nil
end

--- encodeURIComponent: everything but letters, digits and -_.!~*'() is escaped.
local function encode_component(s)
  return (s:gsub("[^%w%-_%.!~%*'%(%)]", function(c)
    return ('%%%02X'):format(c:byte())
  end))
end

--- A link to the file at a commit, using the host's line-anchor style. Unknown hosts get GitHub's.
---@param remote string
---@param commit string
---@param repo_path string Path inside the repository, with forward slashes.
---@param range? agentpath.Range
---@return string?
function M.permalink(remote, commit, repo_path, range)
  local web = M.web_url_for(remote)
  if not web or commit == '' then
    return nil
  end
  local host = web:match('^https?://([^/]+)'):gsub(':%d+$', '')
  local segments = vim.tbl_map(encode_component, vim.split(repo_path, '/', { plain = true }))
  local file = table.concat(segments, '/')
  local multi = range and range.last ~= range.first

  if host:find('gitlab', 1, true) then
    return ('%s/-/blob/%s/%s'):format(web, commit, file)
      .. (range and ('#L%d%s'):format(range.first, multi and '-' .. range.last or '') or '')
  end
  if host:find('bitbucket', 1, true) then
    return ('%s/src/%s/%s'):format(web, commit, file)
      .. (range and ('#lines-%d%s'):format(range.first, multi and ':' .. range.last or '') or '')
  end
  return ('%s/blob/%s/%s'):format(web, commit, file)
    .. (range and ('#L%d%s'):format(range.first, multi and '-L' .. range.last or '') or '')
end

return M
