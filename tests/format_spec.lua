local format = require('agentpath.format')

local templates = {
  no_selection = '@{path}',
  single_line = '@{path} line {line}',
  multi_line = '@{path} lines {start}-{end}',
}
local git = { template = ' (branch: {branch}, commit: {shortCommit})', requires = 'commit', block = false }
local symbol = { template = ' (in {symbol})', requires = 'symbol', block = false }
local snippet = { template = '\n{fence}{language}\n{code}\n{fence}', requires = 'code', block = true }
local problems = { template = '\nProblems:\n{diagnostics}', requires = 'diagnostics', block = true }

local function options(...)
  return { templates = templates, sections = { ... } }
end

describe('format_reference', function()
  local vars = { path = 'path/to/file.ts' }

  it('formats each selection shape with the default templates', function()
    eq('@path/to/file.ts', format.format_reference(options(), vars))
    eq('@path/to/file.ts line 10', format.format_reference(options(), vars, { first = 10, last = 10 }))
    eq('@path/to/file.ts lines 10-20', format.format_reference(options(), vars, { first = 10, last = 20 }))
  end)

  it('appends sections in order', function()
    local out = format.format_reference(
      options(symbol, git),
      {
        path = 'path/to/file.ts',
        symbol = 'Session.isExpired',
        branch = 'main',
        commit = 'abc1234def',
        shortCommit = 'abc1234',
      },
      { first = 3, last = 7 }
    )
    eq('@path/to/file.ts lines 3-7 (in Session.isExpired) (branch: main, commit: abc1234)', out)
  end)

  it('blanks line variables when there is no range', function()
    local t = vim.tbl_extend('force', templates, { no_selection = '@{path}{line}' })
    eq('@path/to/file.ts', format.format_reference({ templates = t, sections = {} }, vars))
  end)

  it('skips sections whose required variable is empty', function()
    local out = format.format_reference(
      options(symbol, git, problems),
      { path = 'path/to/file.ts', symbol = '', commit = '', diagnostics = '' },
      { first = 3, last = 7 }
    )
    eq('@path/to/file.ts lines 3-7', out)
  end)
end)

describe('snippets', function()
  local vars = { path = 'a.ts', language = 'typescript', code = 'const x = 1;\nconst y = 2;' }

  it('appends a fenced code block when there is a selection', function()
    eq(
      '@a.ts lines 1-2\n```typescript\nconst x = 1;\nconst y = 2;\n```',
      format.format_reference(options(snippet), vars, { first = 1, last = 2 })
    )
  end)

  it('skips the snippet without code', function()
    eq('@a.ts', format.format_reference(options(snippet), vim.tbl_extend('force', vars, { code = '' })))
  end)

  it('lengthens the fence when the code contains backticks', function()
    eq('```', format.fence_for('plain'))
    eq('````', format.fence_for('```md\n```'))
  end)
end)

describe('truncate_lines', function()
  local code = 'a\nb\nc\nd\ne\nf\ng'
  it('keeps everything when the limit is 0 or not reached', function()
    eq(code, format.truncate_lines(code, 0))
    eq(code, format.truncate_lines(code, 7))
  end)
  it('cuts after the limit and counts what was left out', function()
    eq('a\nb\nc\nd\ne\n... (2 more lines)', format.truncate_lines(code, 5))
    eq('a\nb\nc\nd\ne\nf\n... (1 more line)', format.truncate_lines(code, 6))
  end)
end)

describe('format_problems', function()
  it('formats one problem per line', function()
    local out = format.format_problems({
      {
        line = 12,
        end_line = 12,
        severity = 'error',
        message = "Argument of type 'string'\n  is not assignable.",
        source = 'ts',
        code = '2345',
      },
      { line = 14, end_line = 14, severity = 'warning', message = 'Unused variable.' },
    })
    eq(
      "- line 12, error ts(2345): Argument of type 'string' is not assignable.\n- line 14, warning: Unused variable.",
      out
    )
  end)
end)

describe('render', function()
  it('leaves unknown placeholders untouched', function()
    eq('a.ts {nope}', format.render('{path} {nope}', { path = 'a.ts' }))
  end)
  it('does not re-expand placeholders inside substituted values', function()
    eq('{path} a.ts', format.render('{selection} {path}', { selection = '{path}', path = 'a.ts' }))
  end)
  it('keeps % in values as written', function()
    eq('100% a.ts', format.render('{x} {path}', { x = '100%', path = 'a.ts' }))
  end)
end)

describe('quote_path', function()
  it('quotes paths with whitespace when needed', function()
    eq('src/a.ts', format.quote_path('src/a.ts', 'when_needed'))
    eq('"src/my file.ts"', format.quote_path('src/my file.ts', 'when_needed'))
  end)
  it('honours always and never', function()
    eq('"src/a.ts"', format.quote_path('src/a.ts', 'always'))
    eq('src/my file.ts', format.quote_path('src/my file.ts', 'never'))
  end)
  it('escapes embedded quotes', function()
    eq('"say \\"hi\\".ts"', format.quote_path('say "hi".ts', 'when_needed'))
  end)
end)

describe('uses', function()
  it('detects variables in templates and sections', function()
    eq(false, format.uses(options(), 'branch', 'commit'))
    eq(true, format.uses(options(git), 'commit', 'shortCommit'))
    local t = vim.tbl_extend('force', templates, { multi_line = '{permalink}' })
    eq(true, format.uses({ templates = t, sections = {} }, 'permalink'))
  end)
end)
