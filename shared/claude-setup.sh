# shellcheck shell=bash
# shared/claude-setup.sh - sourced by mac/bootstrap.sh and wsl/bootstrap.sh.
#
# Two steps that are the same on every platform, kept in one place so the Mac
# and WSL bootstraps cannot drift apart:
#
#   eh_claude_setup     command-line tools (gh, jq, ripgrep), then the standard
#                       Claude Code setup: ~/.claude/settings.json (merged, never
#                       clobbered), a starter global ~/.claude/CLAUDE.md, the
#                       status line, ~/.tmux.conf, and the newProject and
#                       refreshAliases skills.
#   eh_templates_setup  GitHub sign-in, the machine's client name
#                       (~/.claude/templates-slug), the clean copy of its
#                       templates repo, and the baseline templates every machine
#                       gets: go, adopt-template, securityOfficer and
#                       claudeDoctor.
#
# Relies on the caller's helpers: say ok warn err hd confirm ask press_enter
# sub_begin sub_end. Must run on bash 3.2 with BSD userland (stock macOS): no
# readlink -f, no associative arrays, no ${var,,}.
#
# Never overwrites a file the person already has. Stores no secrets; GitHub
# credentials are held by gh itself.

EH_INSTALL_RAW="${EH_INSTALL_RAW:-https://raw.githubusercontent.com/equityhammer/install/main}"
EH_TEMPLATES_ORG="${EH_TEMPLATES_ORG:-10ofyou}"
EH_BASELINE_TEMPLATES="go adopt-template securityOfficer claudeDoctor"
EH_RETENTION_DAYS=3650

# Where this file was loaded from, so a local checkout uses its own copies of
# the vendored files instead of the published ones. Empty when fetched by URL.
EH_SHARED_DIR="${EH_SHARED_DIR:-}"

# eh_fetch <install-repo path> <dest>: copy from the local checkout if there
# is one, otherwise download from the published install repo.
eh_fetch() {
  local rel="$1" dest="$2"
  if [ -n "$EH_SHARED_DIR" ] && [ -f "$EH_SHARED_DIR/../$rel" ]; then
    cp "$EH_SHARED_DIR/../$rel" "$dest"
  else
    curl -fsSL "$EH_INSTALL_RAW/$rel" -o "$dest"
  fi
}

# eh_resolve_dir <path>: print the physical path (readlink -f is not on macOS).
eh_resolve_dir() {
  (cd "$1" 2>/dev/null && pwd -P)
}

# --------------------------------------------------------------------------
# Command-line tools
# --------------------------------------------------------------------------
eh_install_cli_tools() {
  local missing="" t
  for t in gh jq rg; do
    command -v "$t" >/dev/null 2>&1 || missing="$missing $t"
  done
  if [ -z "$missing" ]; then
    ok "gh, jq and ripgrep are already installed."
    return 0
  fi
  say "Installing:${missing} (gh is the GitHub command line, jq reads JSON,"
  say "rg is ripgrep, a fast search Claude Code uses constantly)."

  if [ "$(uname -s)" = "Darwin" ]; then
    local pkgs=""
    for t in $missing; do
      case "$t" in rg) pkgs="$pkgs ripgrep" ;; *) pkgs="$pkgs $t" ;; esac
    done
    sub_begin "brew install$pkgs"
    # shellcheck disable=SC2086
    brew install $pkgs </dev/tty || warn "brew could not install everything; check the output above."
    sub_end "brew install$pkgs"
    return 0
  fi

  # Linux / WSL. gh comes from GitHub's own apt repository; the Ubuntu
  # package is often far behind.
  case "$missing" in
    *gh*)
      say "${BOLD}Sudo needed${NC} to add GitHub's apt repository for gh."
      sub_begin "GitHub CLI apt repository"
      sudo mkdir -p -m 755 /etc/apt/keyrings </dev/tty
      curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
      sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
      echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
      sudo apt-get update </dev/tty
      sub_end "GitHub CLI apt repository"
      ;;
  esac
  local apt_pkgs=""
  for t in $missing; do
    case "$t" in rg) apt_pkgs="$apt_pkgs ripgrep" ;; *) apt_pkgs="$apt_pkgs $t" ;; esac
  done
  sub_begin "sudo apt-get install$apt_pkgs"
  # shellcheck disable=SC2086
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y $apt_pkgs </dev/tty \
    || warn "apt could not install everything; check the output above."
  sub_end "sudo apt-get install$apt_pkgs"
}

# --------------------------------------------------------------------------
# Claude Code setup
# --------------------------------------------------------------------------
eh_merge_settings() {
  local dst="$HOME/.claude/settings.json" new tmp
  new="$(mktemp "${TMPDIR:-/tmp}/eh-settings.XXXXXX")"
  if ! eh_fetch claude/settings.json "$new"; then
    warn "Could not download the standard settings.json. Skipping it."
    rm -f "$new"; return 0
  fi
  if [ ! -s "$dst" ]; then
    mv "$new" "$dst"
    ok "Wrote ~/.claude/settings.json (status line, safe permissions, keep conversations $EH_RETENTION_DAYS days)."
    return 0
  fi
  if ! command -v jq >/dev/null 2>&1 || ! jq empty "$dst" >/dev/null 2>&1; then
    warn "~/.claude/settings.json exists but I cannot read it as JSON. Leaving it alone;"
    warn "Claude Doctor can merge the standard settings in with you."
    rm -f "$new"; return 0
  fi
  # Merge: keep everything the person has; add what is missing. Retention
  # only ever goes UP (an unset value means 30 days, which deletes history).
  tmp="$(mktemp "${TMPDIR:-/tmp}/eh-settings.XXXXXX")"
  cp "$dst" "$dst.bak-$(date +%Y%m%d%H%M%S)"
  jq --slurpfile n "$new" '
      ($n[0]) as $s
      | .cleanupPeriodDays = ([(.cleanupPeriodDays // 0), $s.cleanupPeriodDays] | max)
      | .statusLine = (.statusLine // $s.statusLine)
      | .permissions.allow = (((.permissions.allow // []) + $s.permissions.allow) | unique)
      | .permissions.deny  = (((.permissions.deny  // []) + $s.permissions.deny)  | unique)
    ' "$dst" > "$tmp" && mv "$tmp" "$dst"
  rm -f "$new" "$tmp"
  ok "Merged the standard settings into your existing ~/.claude/settings.json (backup kept beside it)."
}

eh_claude_setup() {
  say ""
  say "${BOLD}Now the standard Claude Code setup.${NC} Nothing here replaces a file"
  say "you already have; where you have one, I add only what is missing."
  say ""
  eh_install_cli_tools
  mkdir -p "$HOME/.claude/skills"
  # Where the standard files came from, so Claude Doctor can fetch fresh
  # copies later without the address being baked into the template.
  printf '%s\n' "$EH_INSTALL_RAW" > "$HOME/.claude/install-source"

  # 1. settings.json
  eh_merge_settings

  # 2. Starter global CLAUDE.md. Step 4 may have left an empty one.
  if [ ! -s "$HOME/.claude/CLAUDE.md" ]; then
    if eh_fetch claude/CLAUDE.md "$HOME/.claude/CLAUDE.md"; then
      ok "Wrote a starter ~/.claude/CLAUDE.md (the house rules every session reads)."
    else
      warn "Could not download the starter CLAUDE.md."
    fi
  else
    ok "~/.claude/CLAUDE.md already has content; leaving it as it is."
  fi

  # 3. Status line
  if [ ! -f "$HOME/.claude/statusline.sh" ]; then
    if eh_fetch claude/statusline.sh "$HOME/.claude/statusline.sh"; then
      chmod +x "$HOME/.claude/statusline.sh"
      ok "Installed the status line (~/.claude/statusline.sh)."
    else
      warn "Could not download the status line script."
    fi
  else
    ok "A status line script is already in place; leaving it."
  fi

  # 4. tmux config. go appends its own binding to it later.
  if [ ! -f "$HOME/.tmux.conf" ]; then
    if eh_fetch claude/tmux.conf "$HOME/.tmux.conf"; then
      ok "Installed ~/.tmux.conf (mouse, scrollback, copy and paste)."
    else
      warn "Could not download tmux.conf."
    fi
  else
    ok "~/.tmux.conf already exists; leaving it."
  fi
  # The standard tmux.conf ends by loading the tmux plugin manager (TPM),
  # which brings tmux sessions back after a reboot. Without it tmux prints
  # an error at start-up, so fetch it whenever the config asks for it.
  if grep -q 'tmux/plugins/tpm/tpm' "$HOME/.tmux.conf" 2>/dev/null \
     && [ ! -d "$HOME/.tmux/plugins/tpm" ]; then
    if git clone -q https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"; then
      ok "Installed the tmux plugin manager. Inside tmux, press the prefix then"
      ok "capital I once to fetch the plugins (session restore after reboot)."
    else
      warn "Could not download the tmux plugin manager; tmux will warn at start-up."
    fi
  fi

  # 5. Skills
  local s
  for s in newProject refreshAliases; do
    if [ -f "$HOME/.claude/skills/$s/SKILL.md" ]; then
      ok "Skill $s already installed."
      continue
    fi
    mkdir -p "$HOME/.claude/skills/$s"
    if eh_fetch "claude/skills/$s/SKILL.md" "$HOME/.claude/skills/$s/SKILL.md"; then
      ok "Installed the $s skill."
    else
      rmdir "$HOME/.claude/skills/$s" 2>/dev/null || true
      warn "Could not download the $s skill."
    fi
  done
  say ""
  say "Claude Doctor will walk you through what each of these does the first"
  say "time you open it, and can tailor the status line with you."
}

# --------------------------------------------------------------------------
# GitHub and templates
# --------------------------------------------------------------------------

# The workspace must be ONE real folder. If ~/agentProjects is a real folder
# and an older workspace also exists, cloning into it would split the work.
eh_workspace_ok() {
  local ap="$HOME/agentProjects" legacy="$HOME/claudeProjects" a b
  if [ ! -e "$ap" ]; then
    err "~/agentProjects does not exist. Step 4 should have created it; re-run that step."
    return 1
  fi
  if [ -d "$legacy" ] && [ ! -L "$ap" ]; then
    a="$(eh_resolve_dir "$ap")"; b="$(eh_resolve_dir "$legacy")"
    if [ "$a" != "$b" ]; then
      err "~/agentProjects and ~/claudeProjects are two separate real folders."
      err "Cloning now would split your workspace. Merge them into one and make"
      err "~/agentProjects a link to it, then re-run this step. Claude Doctor can help."
      return 1
    fi
  fi
  return 0
}

eh_record_adopted() {
  local name="$1" note="$2" f="$HOME/.claude/templates-adopted"
  [ -f "$f" ] || printf '%s\n' "# <template> <adopted|skipped> <YYYY-MM-DD> <note>" > "$f"
  grep -q "^$name " "$f" 2>/dev/null && return 0
  printf '%s adopted %s %s\n' "$name" "$(date +%Y-%m-%d)" "$note" >> "$f"
}

eh_templates_setup() {
  say ""
  say "${BOLD}Your templates.${NC} We keep a private GitHub repository for you with"
  say "ready-made tools and project blueprints, called templates. This step"
  say "signs this machine in to GitHub, downloads a clean copy of that"
  say "repository, and installs four templates every machine gets:"
  say "  go               jump to any project in one command"
  say "  adopt-template   copies a template into your workspace and notes"
  say "                   where it came from"
  say "  securityOfficer  works through security advisories for your tools"
  say "  claudeDoctor     Claude Doctor, for anything about Claude Code itself"
  say ""

  if ! command -v gh >/dev/null 2>&1; then
    warn "gh is not installed, so I cannot set up templates now. Re-run this step later."
    return 0
  fi
  if ! confirm "Set up your templates now, sir? (you need the client name we gave you)"; then
    warn "Skipping templates. Re-run the bootstrap and choose this step any time."
    return 0
  fi
  eh_workspace_ok || return 0

  # 1. GitHub sign-in
  if gh auth status >/dev/null 2>&1; then
    ok "Already signed in to GitHub as $(gh api user --jq .login 2>/dev/null || echo 'an account')."
  else
    say ""
    say "Sign in with the GitHub account we invited to your templates repository."
    say "gh shows a one-time code and a link; open the link, paste the code, approve."
    sub_begin "gh auth login"
    gh auth login --hostname github.com --git-protocol https --web </dev/tty || true
    sub_end "gh auth login"
    if ! gh auth status >/dev/null 2>&1; then
      warn "GitHub sign-in did not complete. Re-run this step when you are ready."
      return 0
    fi
    gh auth setup-git >/dev/null 2>&1 || true
    ok "Signed in to GitHub as $(gh api user --jq .login 2>/dev/null || echo 'your account')."
  fi

  # 2. Client name (slug)
  local slug_file="$HOME/.claude/templates-slug" slug="" repo
  [ -f "$slug_file" ] && slug="$(head -1 "$slug_file" | tr -d '[:space:]')"
  while true; do
    slug="$(ask "Your client name for templates, e.g. example-co (Enter to skip)" "$slug")"
    slug="$(printf '%s' "$slug" | tr 'A-Z' 'a-z' | tr -d '[:space:]')"
    slug="${slug%-templates}"
    if [ -z "$slug" ]; then
      warn "No client name given. Skipping templates for now."
      return 0
    fi
    repo="$EH_TEMPLATES_ORG/$slug-templates"
    if gh repo view "$repo" --json name >/dev/null 2>&1; then
      break
    fi
    warn "I cannot open $repo with this GitHub account."
    say "  Two usual reasons: the name is spelled differently, or the invitation"
    say "  to the repository has not been accepted yet. Accept it here:"
    say "    https://github.com/$repo/invitations"
    confirm "Try again, sir?" || return 0
  done
  printf '%s\n' "$slug" > "$slug_file"
  ok "This machine is registered as $slug (saved in ~/.claude/templates-slug)."

  # 3. Clean copy of the templates repo
  local clone="$HOME/agentProjects/_templates/$slug-templates"
  if [ -d "$clone/.git" ]; then
    sub_begin "git pull"
    git -C "$clone" pull --ff-only || warn "Could not update the clean copy; continuing with what is there."
    sub_end "git pull"
  else
    mkdir -p "$HOME/agentProjects/_templates"
    sub_begin "gh repo clone"
    if ! gh repo clone "$repo" "$clone"; then
      sub_end "gh repo clone"
      warn "Could not download $repo. Re-run this step later."
      return 0
    fi
    sub_end "gh repo clone"
  fi
  ok "Clean copy at ~/agentProjects/_templates/$slug-templates"
  say "  ${BOLD}That folder is the clean copy:${NC} nobody edits it and nobody opens"
  say "  Claude in it, because updates land there. Work in the copies under"
  say "  ~/agentProjects instead."

  # 4. Baseline templates
  local t
  for t in $EH_BASELINE_TEMPLATES; do
    if [ ! -d "$clone/$t" ]; then
      warn "$t is not in your templates repo yet. Ask us to add it."
      continue
    fi
    case "$t" in
      go|adopt-template)
        # Tools: install.sh links them into ~/.local/bin from the clean copy,
        # so a git pull there updates them.
        sub_begin "$t install.sh"
        if (cd "$clone/$t" && bash ./install.sh); then
          sub_end "$t install.sh"
          eh_record_adopted "$t" "installed by the bootstrap, linked from the clean copy"
          ok "Installed $t."
        else
          sub_end "$t install.sh"
          warn "$t did not install cleanly; Claude Doctor can look at it with you."
        fi
        ;;
      *)
        # Blueprints: a working copy in the workspace, stamped with its origin.
        # Older bootstraps made an empty claudeDoctor folder; clear it so
        # adopt-template (which never overwrites) can fill it.
        if [ -d "$HOME/agentProjects/$t" ] && [ -z "$(ls -A "$HOME/agentProjects/$t" 2>/dev/null)" ]; then
          rmdir "$HOME/agentProjects/$t"
        fi
        if [ -f "$HOME/agentProjects/$t/TEMPLATE-ORIGIN" ]; then
          ok "$t is already in your workspace."
          eh_record_adopted "$t" "already present when the bootstrap ran"
        elif [ -e "$HOME/agentProjects/$t" ]; then
          warn "~/agentProjects/$t already exists and did not come from your templates."
          warn "Leaving it alone. Claude Doctor or we can help you swap it for the template."
        elif command -v adopt-template >/dev/null 2>&1 || [ -x "$HOME/.local/bin/adopt-template" ]; then
          sub_begin "adopt-template $t"
          PATH="$HOME/.local/bin:$PATH" adopt-template "$t" || warn "adopt-template could not copy $t."
          sub_end "adopt-template $t"
          [ -d "$HOME/agentProjects/$t" ] && ok "Copied $t into ~/agentProjects/$t"
        else
          warn "adopt-template is not available, so $t was not copied."
        fi
        ;;
    esac
  done
  say ""
  say "To see what else your templates repo offers, and what this machine has"
  say "adopted, run ${BOLD}templates-check${NC} at any time."
}
