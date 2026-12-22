-- The function, class or method around a range: from the language server, or else from treesitter.

local M = {}

local TIMEOUT_MS = 2000

---@class agentpath.SymbolNode 1-based lines.
---@field name string
---@field first integer
---@field last integer
---@field minor boolean Variables, properties and the like: named only at the top level, never as a nested location.
---@field children agentpath.SymbolNode[]

local kind = vim.lsp.protocol.SymbolKind
local MINOR = {
  [kind.Variable] = true,
  [kind.Constant] = true,
  [kind.Property] = true,
  [kind.Field] = true,
  [kind.EnumMember] = true,
  [kind.TypeParameter] = true,
  [kind.Key] = true,
}

--- Dotted path of the innermost symbol that contains the whole range, such as `AuthService.login`.
---@param symbols agentpath.SymbolNode[]
---@param range agentpath.Range
---@return string?
function M.enclosing(symbols, range)
  local names = {}
  local level = symbols
  local depth = 0
  while true do
    local innermost
    for _, s in ipairs(level) do
      if s.first <= range.first and s.last >= range.last and (depth == 0 or not s.minor) then
        if not innermost or s.last - s.first < innermost.last - innermost.first then
          innermost = s
        end
      end
    end
    if not innermost then
      break
    end
    table.insert(names, innermost.name)
    level = innermost.children
    depth = depth + 1
  end
  return #names > 0 and table.concat(names, '.') or nil
end

--- The language server's symbols, or nil when no server attached to the buffer offers them.
---@param bufnr integer
---@return agentpath.SymbolNode[]?
function M.from_lsp(bufnr)
  if #vim.lsp.get_clients({ bufnr = bufnr, method = 'textDocument/documentSymbol' }) == 0 then
    return nil
  end
  -- A server that's still starting can take a while; better to leave the symbol out than stall the copy.
  local responses = vim.lsp.buf_request_sync(
    bufnr,
    'textDocument/documentSymbol',
    { textDocument = vim.lsp.util.make_text_document_params(bufnr) },
    TIMEOUT_MS
  )
  local result
  for _, response in pairs(responses or {}) do
    if type(response.result) == 'table' and #response.result > 0 then
      result = response.result
      break
    end
  end
  if not result then
    return nil
  end

  local function to_node(s)
    return {
      name = s.name,
      first = s.range.start.line + 1,
      last = s.range['end'].line + 1,
      minor = MINOR[s.kind] or false,
      children = vim.tbl_map(to_node, s.children or {}),
    }
  end
  if result[1].range then
    return vim.tbl_map(to_node, result)
  end
  -- Older servers send a flat list; the container name stands in for the hierarchy, and since
  -- everything in it is top level to `enclosing`, nested variables are dropped here instead.
  local nodes = {}
  for _, s in ipairs(result) do
    if not (s.containerName and s.containerName ~= '' and MINOR[s.kind]) then
      table.insert(nodes, {
        name = (s.containerName and s.containerName ~= '') and (s.containerName .. '.' .. s.name) or s.name,
        first = s.location.range.start.line + 1,
        last = s.location.range['end'].line + 1,
        minor = MINOR[s.kind] or false,
        children = {},
      })
    end
  end
  return nodes
end

local CONTAINER = {
  'function',
  'method',
  'class',
  'struct',
  'interface',
  'impl',
  'module',
  'mod',
  'enum',
  'trait',
  'namespace',
  'constructor',
}
local DECLARATION = { '_definition$', '_declaration$', '_item$', '^function$' }
-- Fields that name an anonymous function from where it's assigned: `const f = () => {}`, `M.f = function() end`.
local ASSIGNED = { 'name', 'key', 'left' }

local function matches_any(s, patterns, plain)
  for _, pattern in ipairs(patterns) do
    if s:find(pattern, 1, plain) then
      return true
    end
  end
  return false
end

local function field_text(node, fields, bufnr)
  for _, field in ipairs(fields) do
    local named = node:field(field)[1]
    if named then
      return (vim.treesitter.get_node_text(named, bufnr):gsub('%s+', ' '))
    end
  end
end

local function name_of(node, bufnr)
  local type = node:type()
  local declaration = matches_any(type, CONTAINER, true) and matches_any(type, DECLARATION, false)
  if not declaration and type ~= 'arrow_function' and type ~= 'function_expression' then
    return nil
  end
  local name = field_text(node, { 'name', 'type' }, bufnr)
  if name then
    return name
  end
  -- An anonymous function: name it after what it's assigned to, a level or two up.
  local parent = node:parent()
  for _ = 1, 2 do
    if not parent then
      break
    end
    name = field_text(parent, ASSIGNED, bufnr)
    if name then
      return name
    end
    -- Lua's `M.f = function() end` keeps the target in an unnamed variable list.
    if parent:type() == 'assignment_statement' and parent:named_child(0) then
      return (vim.treesitter.get_node_text(parent:named_child(0), bufnr):gsub('%s+', ' '))
    end
    parent = parent:parent()
  end
end

--- The dotted path of the declarations around the range, from treesitter.
---@param bufnr integer
---@param range agentpath.Range
---@return string?
function M.from_treesitter(bufnr, range)
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr)
  if not ok or not parser then
    return nil
  end
  parser:parse()
  local line = vim.api.nvim_buf_get_lines(bufnr, range.first - 1, range.first, false)[1] or ''
  local node = vim.treesitter.get_node({
    bufnr = bufnr,
    pos = { range.first - 1, (line:find('%S') or 1) - 1 },
    ignore_injections = false,
  })
  local names = {}
  while node do
    local first, _, last = node:range()
    if first <= range.first - 1 and last >= range.last - 1 then
      local name = name_of(node, bufnr)
      if name then
        table.insert(names, 1, name)
      end
    end
    node = node:parent()
  end
  return #names > 0 and table.concat(names, '.') or nil
end

--- The enclosing symbol's name, or nil.
---@param bufnr integer
---@param range agentpath.Range
---@return string?
function M.find(bufnr, range)
  local nodes = M.from_lsp(bufnr)
  if nodes then
    return M.enclosing(nodes, range)
  end
  return M.from_treesitter(bufnr, range)
end

return M
