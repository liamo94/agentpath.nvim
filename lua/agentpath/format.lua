-- Turns templates and variables into references. Nothing here touches the editor, so it can be tested on its own.

local M = {}

---@class agentpath.Range 1-based, inclusive lines.
---@field first integer
---@field last integer

---@class agentpath.Templates
---@field no_selection string
---@field single_line string
---@field multi_line string

---@class agentpath.Section
---@field template string
---@field requires string The section is left out when this variable is empty.
---@field block boolean Goes below the reference (code, diffs, problems) rather than on its line.

---@class agentpath.FormatOptions
---@field templates agentpath.Templates
---@field sections agentpath.Section[]

---@class agentpath.Problem
---@field line integer
---@field end_line integer
---@field severity 'error'|'warning'
---@field message string
---@field source? string
---@field code? string

--- Wraps a path in double quotes so agents don't stop reading it at the first space.
---@param path string
---@param mode 'when_needed'|'always'|'never'
function M.quote_path(path, mode)
  if mode == 'never' or (mode == 'when_needed' and not path:find('%s')) then
    return path
  end
  return '"' .. path:gsub('"', '\\"') .. '"'
end

--- Replaces `{name}` placeholders. Unknown names are left as they are so typos stay visible.
---@param template string
---@param vars table<string, string|number>
function M.render(template, vars)
  return (
    template:gsub('{([%w_]+)}', function(name)
      local value = vars[name]
      return value ~= nil and tostring(value) or nil
    end)
  )
end

---@param templates agentpath.Templates
---@param range? agentpath.Range
function M.template_for(templates, range)
  if not range then
    return templates.no_selection
  end
  return range.first == range.last and templates.single_line or templates.multi_line
end

--- Whether any template or section refers to one of the variables, so slow lookups can be skipped.
---@param options agentpath.FormatOptions
---@param ... string
function M.uses(options, ...)
  local templates = vim.tbl_values(options.templates)
  for _, section in ipairs(options.sections) do
    table.insert(templates, section.template)
  end
  for _, name in ipairs({ ... }) do
    for _, template in ipairs(templates) do
      if template:find('{' .. name .. '}', 1, true) then
        return true
      end
    end
  end
  return false
end

--- A backtick fence one longer than any backtick run in the code, so the code can't close it early.
---@param code string
function M.fence_for(code)
  local longest = 0
  for run in code:gmatch('`+') do
    longest = math.max(longest, #run)
  end
  return string.rep('`', math.max(3, longest + 1))
end

--- Keeps the first `max` lines and replaces the rest with a count. A `max` of 0 keeps everything.
---@param text string
---@param max integer
function M.truncate_lines(text, max)
  local lines = vim.split(text, '\n', { plain = true })
  if max <= 0 or #lines <= max then
    return text
  end
  local remaining = #lines - max
  local kept = vim.list_slice(lines, 1, max)
  table.insert(kept, ('... (%d more %s)'):format(remaining, remaining == 1 and 'line' or 'lines'))
  return table.concat(kept, '\n')
end

---@param problems agentpath.Problem[]
function M.format_problems(problems)
  local out = {}
  for _, p in ipairs(problems) do
    local id = (p.source and p.code) and ('%s(%s)'):format(p.source, p.code) or (p.source or p.code or '')
    local message = p.message:gsub('%s*\n%s*', ' ')
    table.insert(out, ('- line %d, %s%s: %s'):format(p.line, p.severity, id ~= '' and ' ' .. id or '', message))
  end
  return table.concat(out, '\n')
end

---@param options agentpath.FormatOptions
---@param vars table<string, string|number>
---@param range? agentpath.Range
function M.format_reference(options, vars, range)
  local all = vim.tbl_extend('force', vars, {
    fence = M.fence_for((vars.code or '') .. '\n' .. (vars.diff or '')),
    -- Without a range the line variables are blank, not left as a literal {line}.
    start = range and range.first or '',
    ['end'] = range and range.last or '',
    line = range and range.first or '',
  })
  local out = M.render(M.template_for(options.templates, range), all)
  for _, section in ipairs(options.sections) do
    local value = all[section.requires]
    if value ~= nil and value ~= '' then
      out = out .. M.render(section.template, all)
    end
  end
  return out
end

--- References with blocks under them (code, diffs, problems) read better with a blank line between.
---@param options agentpath.FormatOptions
function M.separator_for(options)
  for _, section in ipairs(options.sections) do
    if section.block then
      return '\n\n'
    end
  end
  return '\n'
end

return M
