# Global instructions

Loaded into every Claude Code session on this machine. Keep it short: everything here costs
context on every turn, so a rule that applies to one project belongs in that project's own
`CLAUDE.md` instead. Add your own rules below the line at the end.

## The workspace

All agent work lives under `~/agentProjects`, one folder per project.

- `~/agentProjects` must be **one real folder**, or a link to it. Check with
  `cd ~/agentProjects && pwd -P`. Never let a `git clone` or `mkdir -p` create a second real
  workspace beside an existing one (for example an older `~/claudeProjects`); if that has
  happened, say so and merge them rather than working around it.
- Every project is its own git repository. Write the `.gitignore` before the first
  `git add`, and keep secrets (`.env`, tokens, keys) and large generated files out of git.
  Check `git diff --cached --name-only` before committing.
- Only commit when asked; only push when asked.

## Templates

Ready-made tools and project blueprints come from this machine's templates repository.

- `~/agentProjects/_templates/<client>-templates` is the **clean copy**. Never edit it and
  never open Claude in it; `git pull` lands there.
- Work happens in a copy under `~/agentProjects/<template>`. Make one with
  `adopt-template <template>`, which also records where the copy came from.
- An improvement worth sharing goes back as a pull request to the templates repository,
  never by editing the clean copy.
- `templates-check` lists what is available and what this machine has adopted.

## Conversations are kept

`cleanupPeriodDays` in `~/.claude/settings.json` is set to a year on purpose. Left unset it
means 30 days, after which old conversations are deleted. Never lower or remove it, and never
delete anything under `~/.claude/projects/`; that folder is the record of what was decided and
why, and the raw material for teaching agents how things are done here. It exists only on
this machine, so it should be backed up.

## Output conventions

- No em dashes or en dashes. Use commas, periods, or semicolons.
- Build the simplest thing that works first. Read existing code before proposing changes.

## MCP servers

An MCP server that runs as a local command belongs in a project's own `.mcp.json`, not in the
global `~/.claude.json`: registered globally, one copy starts for every open session. Remote
(HTTP) servers are fine to register globally.

## When something is wrong

Claude Code itself misbehaving (settings, status line, aliases, tmux, skills) is a job for
Claude Doctor in `~/agentProjects/claudeDoctor`.

---

## This machine's own rules

