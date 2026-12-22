local M = {}

--- Keeps the file headers and the hunks of a unified diff that touch the given lines of the new file.
--- Returns '' when nothing matches. Without a range, every hunk is kept.
---@param diff string
---@param range? agentpath.Range
function M.hunks_for(diff, range)
  local lines = vim.split(diff:gsub('\n$', ''), '\n', { plain = true })
  local first
  for i, line in ipairs(lines) do
    if vim.startswith(line, '@@') then
      first = i
      break
    end
  end
  if not first then
    return ''
  end

  local out = {}
  for i = 1, first - 1 do
    if vim.startswith(lines[i], '--- ') or vim.startswith(lines[i], '+++ ') then
      table.insert(out, lines[i])
    end
  end
  local headers = #out

  local keep = false
  for i = first, #lines do
    local line = lines[i]
    if vim.startswith(line, '@@') then
      if range then
        local start, count = line:match('^@@ %-%d+,?%d* %+(%d+),?(%d*) @@')
        if start then
          start = tonumber(start)
          local finish = start + math.max(tonumber(count) or 1, 1) - 1
          keep = start <= range.last and finish >= range.first
        else
          keep = false
        end
      else
        keep = true
      end
    end
    if keep then
      table.insert(out, line)
    end
  end

  return #out > headers and table.concat(out, '\n') or ''
end

return M
