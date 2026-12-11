# install

Public install scripts for **Equity Hammer** clients.

This repository holds the bootstrap that sets up a fresh machine for the Equity Hammer
agent stack. Everything here is public and safe to share; it contains no client data,
secrets, or internal tooling, just the one-time setup.

## Quick start - one command per platform

There is a single entry point for each world. Each one auto-detects the rest.

**Mac, or an already-open WSL/Ubuntu terminal:**

```bash
curl -fsSL https://raw.githubusercontent.com/equityhammer/install/main/install.sh | bash
```

**Windows (paste into PowerShell):**

```powershell
irm https://raw.githubusercontent.com/equityhammer/install/main/install.ps1 | iex
```

Why two commands and not literally one: PowerShell has no `bash`, and a Mac has no
PowerShell, so no single line runs in both shells. Instead, both funnel into the same
place. `install.sh` detects macOS vs Linux and runs the right bootstrap. `install.ps1`
sets up WSL if needed, then runs that same `install.sh` inside it. One brain, two front
doors.

## What happens

- **`install.sh`** - detects the OS. macOS goes to `mac/bootstrap.sh`; Linux/WSL goes to
  `wsl/bootstrap.sh`.
- **`install.ps1`** - checks for WSL. If missing, offers `wsl --install` (needs admin +
  a reboot), then asks the user to reboot, finish the Ubuntu username/password setup, and
  paste the same line again. If WSL is ready it prepares Windows first, each step asked:
  an IT checklist on company-managed PCs, an SSH key for the Windows user (passed into
  Ubuntu), a scheduled task that starts WSL at boot with nobody signed in, and Chrome
  Remote Desktop. Then it hands off into the distro, where SSH listens on port 2222 with
  root login off, and password login is turned off once a key is confirmed to work.
- **`mac/bootstrap.sh`** and **`wsl/bootstrap.sh`** - the guided "Jarvis" setup: base
  tooling, Claude Code, the standard project workspace, aliases, and (with confirmation)
  Tailscale and OpenClaw. Idempotent, reads prompts from the terminal, stores no secrets,
  pushes nothing.
- **`shared/claude-setup.sh`** - the two steps that are identical on both platforms, loaded
  by both bootstraps right after Claude Code is installed:
  Every item is explained in plain words and confirmed one at a time before it is installed,
  and each answer is logged to `~/.claude/install-choices` so Claude Doctor can offer a
  declined item again later. A declined template is recorded as `skipped` in
  `~/.claude/templates-adopted`.
  - *Standard Claude Code setup:* installs `gh`, `jq` and `ripgrep`; merges
    `claude/settings.json` into `~/.claude/settings.json` (adds what is missing, keeps
    everything else, backs the old file up, and only ever raises `cleanupPeriodDays`, to a
    year by default);
    writes the starter `claude/CLAUDE.md` if the global one is empty; installs the status
    line, `~/.tmux.conf` (plus the tmux plugin manager it loads) and the `newProject` and
    `refreshAliases` skills, all from `claude/` in this repo. Never overwrites an existing
    file.
  - *GitHub and templates:* signs in with `gh`, asks for the client name and checks that
    `10ofyou/<name>-templates` is readable (pointing at the invitation link if not), saves
    it to `~/.claude/templates-slug`, clones the clean copy to
    `~/agentProjects/_templates/<name>-templates`, then installs the baseline every machine
    gets: `go` and `adopt-template` (linked from the clean copy), then `securityOfficer`
    and `claudeDoctor` (copied into the workspace with `adopt-template`). Refuses to clone if `~/agentProjects`
    and an older `~/claudeProjects` are two separate real folders.

  The bootstrap's last step offers to open Claude Code in `~/agentProjects/claudeDoctor`
  with an opening message, so the doctor's first-visit tour finishes the setup: anything
  declined, a backup for conversations, and a checkup. It replaces the script (`exec`), so
  it must stay the final command in both bootstraps. Skipped with a short note when the
  doctor or `claude` is not installed.

  Teaching what these are for (the status line, how templates work, sending improvements
  back) is Claude Doctor's job on its first run, not the script's. Claude Doctor is the
  `claudeDoctor` template; this repo no longer uses `thedoc`.

## Layout

- `install.sh` - universal Unix entry point (Mac + WSL).
- `install.ps1` - universal Windows entry point (PowerShell).
- `mac/` - the macOS bootstrap and its notes.
- `wsl/` - the WSL/Ubuntu bootstrap and its notes.
- `shared/` - steps both bootstraps load (see above). A local checkout uses its own copy.
- `claude/` - what goes into `~/.claude/` and `~/.tmux.conf`: the standard `settings.json`,
  the starter global `CLAUDE.md`, `statusline.sh`, `tmux.conf` and the two skills. This is
  the master copy of these files. Generic and public by design: no client names, hosts or
  IDs ever go in here.

You can still run a platform bootstrap directly if you already know which you want; see the
per-folder README. The two commands above are the recommended path.

## templates-check

`templates-check` is vendored here from `equityhammer/tools` (private) so a client machine
can fetch it over a raw URL. Both bootstraps install it to `~/.local/bin` and schedule
`templates-check --report` daily at 06:10, which files one issue titled
`Adoption report: <host>` on the machine's own `<slug>-templates` repo. That issue is how the
template publisher sees what a machine has installed. Change the script in `tools` and copy
it here; do not edit this copy by hand.
