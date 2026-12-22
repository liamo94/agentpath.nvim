local diff = require('agentpath.diff')
local permalink = require('agentpath.permalink')
local symbols = require('agentpath.symbols')

describe('web_url_for', function()
  it('handles https, ssh and scp-style remotes', function()
    eq(
      'https://github.com/liamo94/agentpath-vscode',
      permalink.web_url_for('https://github.com/liamo94/agentpath-vscode.git')
    )
    eq('https://github.com/a/b', permalink.web_url_for('https://user@github.com/a/b'))
    eq('https://github.com/a/b', permalink.web_url_for('git@github.com:a/b.git'))
    eq(
      'https://gitlab.example.com/group/sub/b',
      permalink.web_url_for('ssh://git@gitlab.example.com:2222/group/sub/b.git')
    )
  end)

  it('keeps an http(s) port but drops an ssh port', function()
    eq('https://gitlab.corp.com:8443/group/repo', permalink.web_url_for('https://gitlab.corp.com:8443/group/repo.git'))
    eq('http://git.local:3000/a/b', permalink.web_url_for('http://git.local:3000/a/b.git'))
    eq('https://git.local/a/b', permalink.web_url_for('ssh://git@git.local:2222/a/b.git'))
  end)

  it('rejects local paths', function()
    eq(nil, permalink.web_url_for('/Users/me/repo'))
    eq(nil, permalink.web_url_for('C:\\repos\\b'))
  end)
end)

describe('permalink', function()
  it("uses each host's line anchors", function()
    eq(
      'https://github.com/a/b/blob/abc/src/my%20file.ts#L10-L20',
      permalink.permalink('git@github.com:a/b.git', 'abc', 'src/my file.ts', { first = 10, last = 20 })
    )
    eq(
      'https://gitlab.com/a/b/-/blob/abc/x.ts#L10-20',
      permalink.permalink('https://gitlab.com/a/b.git', 'abc', 'x.ts', { first = 10, last = 20 })
    )
    eq(
      'https://bitbucket.org/a/b/src/abc/x.ts#lines-10:20',
      permalink.permalink('https://bitbucket.org/a/b.git', 'abc', 'x.ts', { first = 10, last = 20 })
    )
  end)

  it('links a single line, or the whole file without a range', function()
    eq(
      'https://github.com/a/b/blob/abc/x.ts#L4',
      permalink.permalink('git@github.com:a/b.git', 'abc', 'x.ts', { first = 4, last = 4 })
    )
    eq('https://github.com/a/b/blob/abc/x.ts', permalink.permalink('git@github.com:a/b.git', 'abc', 'x.ts'))
  end)
end)

describe('hunks_for', function()
  local d = table.concat({
    'diff --git a/x.ts b/x.ts',
    'index 1111111..2222222 100644',
    '--- a/x.ts',
    '+++ b/x.ts',
    '@@ -1,3 +1,3 @@',
    ' a',
    '-b',
    '+B',
    ' c',
    '@@ -40,2 +40,3 @@',
    ' x',
    '+y',
    ' z',
    '',
  }, '\n')

  it('keeps only hunks that touch the range', function()
    eq('--- a/x.ts\n+++ b/x.ts\n@@ -40,2 +40,3 @@\n x\n+y\n z', diff.hunks_for(d, { first = 41, last = 41 }))
  end)

  it('keeps every hunk without a range', function()
    local count = 0
    for _ in diff.hunks_for(d):gmatch('\n@@') do
      count = count + 1
    end
    eq(2, count)
  end)

  it('returns empty when nothing matches', function()
    eq('', diff.hunks_for(d, { first = 10, last = 20 }))
    eq('', diff.hunks_for('', { first = 1, last = 1 }))
  end)
end)

describe('enclosing', function()
  local function node(name, first, last, children, minor)
    return { name = name, first = first, last = last, children = children or {}, minor = minor or false }
  end
  local tree = {
    node('AuthService', 1, 50, { node('login', 10, 20, { node('token', 12, 12, {}, true) }), node('logout', 22, 30) }),
    node('handler', 60, 70, {}, true),
  }

  it('returns the dotted path of the innermost symbol', function()
    eq('AuthService.login', symbols.enclosing(tree, { first = 12, last = 15 }))
  end)

  it('ignores nested variables but names top-level ones', function()
    eq('AuthService.login', symbols.enclosing(tree, { first = 12, last = 12 }))
    eq('handler', symbols.enclosing(tree, { first = 62, last = 64 }))
  end)

  it('stops at the symbol that contains the whole range', function()
    eq('AuthService', symbols.enclosing(tree, { first = 15, last = 25 }))
    eq(nil, symbols.enclosing(tree, { first = 52, last = 55 }))
  end)
end)
