# agentpath.nvim

[![CI](https://github.com/liamo94/agentpath.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/liamo94/agentpath.nvim/actions/workflows/ci.yml)

Point your coding agent at the exact lines you mean.

Select some code, press your mapping, and paste into Claude Code, Codex, Aider or whichever agent you're working with:

```
@src/auth/session.ts lines 14-16
```

Typing paths and line numbers by hand gets old fast. Describing the code instead ("the expiry check near the bottom of session.ts") makes the agent go searching, and it sometimes finds the wrong thing. A path with line numbers tells it exactly where to read.

When the agent needs more than a location, Agent Path can also copy the code itself, the diagnostics on those lines, your uncommitted changes or a GitHub link. Each of those is off until you turn it on.

This is the Neovim version of [Agent Path for VS Code](https://github.com/liamo94/agentpath-vscode). It writes the same references from the same templates.

## Install

Neovim 0.10 or later. With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  'liamo94/agentpath.nvim',
  cmd = 'AgentPath',
  keys = {
    { '<leader>ca', function() require('agentpath').copy() end, mode = { 'n', 'x' }, desc = 'Copy agent path' },
    { '<leader>cA', function() require('agentpath').copy_with_code() end, mode = { 'n', 'x' }, desc = 'Copy agent path with code' },
  },
  opts = {},
}
```

Agent Path sets no mappings of its own. Calling `setup()` is optional unless you want to change something.

## What gets copied

| You select                          | You get                               |
| ----------------------------------- | ------------------------------------- |
| Nothing                             | `@src/auth/session.ts`                |
| Part of line 14                     | `@src/auth/session.ts line 14`        |
| Lines 14 to 16                      | `@src/auth/session.ts lines 14-16`    |
| `3` then your mapping, on line 14   | `@src/auth/session.ts lines 14-16`    |
| A folder in oil.nvim or netrw       | `@src/auth/`                          |
| Several entries in oil.nvim         | One reference per entry, one per line |
| A file with a space in its name     | `@"docs/release notes.md" lines 3-8`  |

Paths are relative to Neovim's working directory, which is usually where your agent runs too. Files outside it get an absolute path. Set `root` to `{ '.git' }` to use the repository root instead.

If the buffer has unsaved changes, Agent Path writes it before copying. Agents read files from disk, so without the write, the line numbers could point at different code than you selected. If a formatter runs on save and moves your lines, the reference follows them.

To copy the code with the reference, use `copy_with_code()`:

````
@src/auth/session.ts lines 14-16
```typescript
export function isExpired(session: Session): boolean {
  return session.expiresAt < Date.now();
}
```
````

## Commands and mappings

| Command                     | Lua                                         | `<Plug>` mapping                     |
| --------------------------- | ------------------------------------------- | ------------------------------------ |
| `:AgentPath`                | `require('agentpath').copy()`               | `<Plug>(agentpath-copy)`             |
| `:AgentPath copy_code`      | `require('agentpath').copy_with_code()`     | `<Plug>(agentpath-copy-code)`        |
| Operator, such as `ip`      | `require('agentpath').operator()`           | `<Plug>(agentpath-operator)`         |
| Operator with code          | `require('agentpath').operator(true)`       | `<Plug>(agentpath-operator-code)`    |

The commands take a range, so `:'<,'>AgentPath` and `:10,20AgentPath` work. The Lua functions and the `<Plug>` mappings work in normal and visual mode, and take a count in normal mode.

The operator copies whatever a motion or text object covers. Mapped to `<leader>A`, `<leader>Aip` copies the paragraph, and `<leader>Aaf` the function if you have a treesitter text object for it:

```lua
vim.keymap.set('n', '<leader>A', '<Plug>(agentpath-operator)')
```

## Adding more context

Each extra is off by default. Turn one on with `include = true`, and change its wording with `format`.

| Name          | Adds                                                            |
| ------------- | --------------------------------------------------------------- |
| `symbol`      | The function, class or method around the selection              |
| `git`         | The branch and commit                                           |
| `permalink`   | A GitHub, GitLab or Bitbucket link to the lines at this commit  |
| `snippet`     | The selected lines as a code block                              |
| `diff`        | Uncommitted changes that touch the selection                    |
| `diagnostics` | Errors and warnings on the selected lines                       |

With `symbol`, `git` and `diagnostics` on, a copy looks like this:

```
@src/auth/session.ts lines 14-16 (in isExpired) (branch: main, commit: a1b2c3d)
Problems:
- line 15, error typescript(2322): Type 'string' is not assignable to type 'number'.
```

An extra with nothing to add is left out. Outside a git repository you won't get `(branch: , commit: )`, and a selection with no errors gets no `Problems:` heading.

The symbol is the most useful of these. Line numbers go stale as soon as the agent edits the file, but `isExpired` can still be found. Agent Path asks the language server first and falls back to treesitter when no server is attached. Permalinks only work once the commit is pushed.

## Settings

These are the defaults:

```lua
require('agentpath').setup({
  preset = 'default', -- or 'pockagent'
  format = {
    no_selection = '@{path}',
    single_line = '@{path} line {line}',
    multi_line = '@{path} lines {start}-{end}',
  },
  root = 'cwd', -- or root markers such as { '.git' }, or function(path) return dir end
  path_style = 'relative', -- or 'absolute'
  path_quoting = 'when_needed', -- quote paths with spaces; or 'always', 'never'
  empty_selection = 'file', -- or 'line' for the cursor's line
  unsaved_files = 'save', -- or 'warn', 'ignore'
  register = '+',

  symbol = { include = false, format = ' (in {symbol})' },
  git = { include = false, format = ' (branch: {branch}, commit: {shortCommit})' },
  permalink = { include = false, format = '\n{permalink}' },
  snippet = { include = false, format = '\n{fence}{language}\n{code}\n{fence}', max_lines = 0 },
  diff = { include = false, format = '\nUncommitted changes:\n{fence}diff\n{diff}\n{fence}' },
  diagnostics = { include = false, format = '\nProblems:\n{diagnostics}' },

  pockagent = {
    command = '~/.local/bin/pockagent',
    model = '',
    link_folder = true,
    problem_question = 'What’s causing this problem, and how do I fix it?',
  },
})
```

To keep big selections from flooding the chat, set `snippet.max_lines`. With a limit of 3, a 40-line selection copies its first 3 lines and then `... (37 more lines)`. The reference still says `lines 1-40`, so the agent can read the rest from the file.

## Templates

Every `format` is a template. Anything in braces gets replaced:

| Variable                              | Value                                                       |
| ------------------------------------- | ----------------------------------------------------------- |
| `{path}`                              | File path, following `path_style` and `path_quoting`        |
| `{absolutePath}`                      | Full file system path                                       |
| `{fileName}`                          | File name only                                              |
| `{workspace}`                         | Name of the root folder                                     |
| `{language}`                          | The buffer's filetype, such as `typescript`                 |
| `{start}` `{end}` `{line}`            | Selected line numbers. `{line}` is the same as `{start}`    |
| `{selection}`                         | The exact text you selected                                 |
| `{code}`                              | The selected lines in full                                  |
| `{fence}`                             | A backtick fence long enough to wrap `{code}` and `{diff}`  |
| `{symbol}`                            | Enclosing symbol, such as `AuthService.login`               |
| `{permalink}`                         | Link to the lines at the current commit                     |
| `{diff}`                              | Uncommitted changes touching the selection                  |
| `{diagnostics}`                       | Errors and warnings, one per line                           |
| `{branch}` `{commit}` `{shortCommit}` | From git                                                    |
| `{mention}`                           | pockagent's form, `@src/auth/session.ts:14-16`              |

A misspelled variable stays in the output as written, so `{pth}` shows up as `{pth}` and you'll spot it. Agent Path only runs git, reads diagnostics or asks for symbols when a template uses them.

A few alternatives to the default format:

```lua
-- GitHub-style anchors: @src/auth/session.ts#L14-16
format = { single_line = '@{path}#L{line}', multi_line = '@{path}#L{start}-{end}' },

-- path:line, which gF understands: src/auth/session.ts:14
format = { no_selection = '{path}', single_line = '{path}:{line}', multi_line = '{path}:{start}-{end}' },

-- Pin the reference to a commit: @src/auth/session.ts lines 14-16 @ a1b2c3d
git = { include = true, format = ' @ {shortCommit}' },
```

## Using it with pockagent

[pockagent](https://pockagent.com) is a menu bar app for macOS that asks Claude, GPT, Gemini or a model on your Mac. Agent Path has a few commands for it.

| Command                   | Lua                                   | What it does                                                          |
| ------------------------- | ------------------------------------- | --------------------------------------------------------------------- |
| `:AgentPath send`         | `require('agentpath').send()`         | Opens a new pockagent chat with the reference in it, ready for your question |
| `:AgentPath ask [text]`   | `require('agentpath').ask()`          | Asks about the selected code and streams the reply into a split       |
| `:AgentPath ask_problem`  | `require('agentpath').ask_problem()`  | Asks what's wrong with the errors and warnings on the cursor's line   |
| `:AgentPath send_problem` | `require('agentpath').send_problem()` | The same, in a new pockagent chat                                     |

Each has a `<Plug>` mapping too: `<Plug>(agentpath-send)`, `<Plug>(agentpath-ask)`, `<Plug>(agentpath-ask-problem)` and `<Plug>(agentpath-send-problem)`.

`send` writes the reference as pockagent reads it, `@/Users/you/app/src/auth/session.ts:14-16`, and pockagent attaches those lines with their numbers. The path is absolute so it works in any chat. The chat is linked to your root folder if you've linked that folder in pockagent before. pockagent fills the message in and waits for you to send it.

`ask` stays in Neovim. The reply streams into a split on the right, and your cursor stays in the code. In the split, `i` asks a follow-up, `<C-c>` stops the reply, `gy` copies it, `go` opens the chat in pockagent and `q` closes the split. It talks to pockagent's command-line tool, so turn that on first in pockagent → Settings → General → Command-line tool. `:checkhealth agentpath` tells you whether it's on.

To copy references in pockagent's form too, set `preset = 'pockagent'`:

```
@src/auth/session.ts:14-16
@"docs/release notes.md:3-8"
```

Any `format` template you set yourself still wins over the preset.

## Differences from the VS Code extension

Neovim has no multiple cursors, so there's no `multipleSelections` setting or `{ranges}`. There are no notebook templates or `{cell}`, and no `{editorLink}`, since Neovim doesn't handle links from other apps. The lightbulb actions are the `ask_problem` and `send_problem` commands instead.

## Development

```sh
make test     # runs tests/*_spec.lua in a headless Neovim
make format   # stylua
```
