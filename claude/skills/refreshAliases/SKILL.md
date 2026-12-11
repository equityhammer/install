---
description: Regenerate cc-/cn-/dcc-/dcn- project aliases from the projects directory
allowed-tools: Bash
---

Do these steps in order:

1. Find the alias generator script at `~/.local/bin/generate-cc-aliases` (the install
   bootstrap puts it there). If it is missing, tell the user the generator isn't installed
   and suggest re-running the bootstrap's aliases step, or asking Claude Doctor.

2. Run the generator script.

3. Run `grep '^alias ' ~/.cc-project-aliases | sed 's/^alias \([^=]*\)=.*/\1/' | sort -u` to list all generated alias names.

4. Report a short summary: which projects were found, how many aliases were generated, and remind the user to open a new shell (or run `source ~/.cc-project-aliases`) for the aliases to take effect.
