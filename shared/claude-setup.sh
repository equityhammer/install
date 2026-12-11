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

EH_INSTALL_RAW="${EH_INSTALL_RAW:-https://install.10ofyou.ai}"
EH_TEMPLATES_ORG="${EH_TEMPLATES_ORG:-10ofyou}"
EH_BASELINE_TEMPLATES="go adopt-template securityOfficer claudeDoctor"
EH_RETENTION_DAYS=365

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
    if command -v eh_dl >/dev/null 2>&1; then eh_dl "$rel" "$dest"; else curl -fsSL "$EH_INSTALL_RAW/$rel" -o "$dest"; fi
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
#
# Every item is explained and confirmed one at a time, so the person sees
# what changes on their machine and why. Declining is fine; each "no" is
# logged to ~/.claude/install-choices so Claude Doctor can offer it later.
# --------------------------------------------------------------------------

# eh_offer <key> <question>: ask, and log the answer. 0 = yes.
eh_offer() {
  local key="$1" q="$2" f="$HOME/.claude/install-choices"
  if confirm "$q"; then
    printf '%s yes %s\n' "$key" "$(date +%Y-%m-%d)" >> "$f"; return 0
  fi
  printf '%s no %s\n' "$key" "$(date +%Y-%m-%d)" >> "$f"
  warn "Skipped. Claude Doctor can set this up later if you change your mind."
  return 1
}

# eh_settings_apply <jq filter>: apply one change to ~/.claude/settings.json,
# creating it if needed and keeping one backup of the original.
eh_settings_apply() {
  local dst="$HOME/.claude/settings.json" tmp
  [ -s "$dst" ] || printf '{}\n' > "$dst"
  if ! jq empty "$dst" >/dev/null 2>&1; then
    warn "~/.claude/settings.json is not valid JSON, so I will not touch it."
    warn "Claude Doctor can help you repair it."
    return 1
  fi
  [ -f "$dst.bak-before-install" ] || cp "$dst" "$dst.bak-before-install"
  tmp="$(mktemp "${TMPDIR:-/tmp}/eh-settings.XXXXXX")"
  if jq "$1" "$dst" > "$tmp"; then mv "$tmp" "$dst"; else rm -f "$tmp"; return 1; fi
}

eh_setting_retention() {
  local cur
  cur="$(jq -r '.cleanupPeriodDays // empty' "$HOME/.claude/settings.json" 2>/dev/null || true)"
  if [ -n "$cur" ] && [ "$cur" -ge "$EH_RETENTION_DAYS" ] 2>/dev/null; then
    ok "Conversations are already kept for $cur days."
    return 0
  fi
  say ""
  say "${BOLD}1. Keep your conversations.${NC}"
  if [ -n "$cur" ]; then
    say "Claude Code is set to delete conversations after $cur days."
  else
    say "Out of the box, Claude Code ${BOLD}deletes your conversations after 30 days${NC}."
  fi
  say "Those conversations are valuable: they record what was decided and why,"
  say "what was tried and did not work, and they are the raw material for"
  say "teaching your agents how you like things done. We recommend keeping"
  say "them for at least a year ($EH_RETENTION_DAYS days)."
  say ""
  say "They live in ~/.claude/projects/ on this machine only, so we also"
  say "recommend backing that folder up; Claude Doctor can help you set that up."
  eh_offer retention "Keep conversations for $EH_RETENTION_DAYS days instead, sir?" || return 0
  eh_settings_apply ".cleanupPeriodDays = $EH_RETENTION_DAYS" \
    && ok "Conversations are now kept for $EH_RETENTION_DAYS days."
}

eh_setting_permissions() {
  say ""
  say "${BOLD}2. Safety rules for what Claude may read.${NC}"
  say "These block Claude from ever reading your SSH keys, .env files and"
  say "credential files, even if it is asked to. They also let it read files"
  say "in your home folder and run a few harmless read-only commands (git"
  say "status, git log, ls, searching files) without asking you every time."
  say "Anything you have set already is kept."
  eh_offer permissions "Add these safety rules, sir?" || return 0
  local std="$1"
  # Creates the file if needed, checks it is valid JSON, keeps the backup.
  eh_settings_apply '.' || return 0
  local dst="$HOME/.claude/settings.json" tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/eh-settings.XXXXXX")"
  if jq --slurpfile n "$std" '
        ($n[0]) as $s
      | .permissions.allow = (((.permissions.allow // []) + $s.permissions.allow) | unique)
      | .permissions.deny  = (((.permissions.deny  // []) + $s.permissions.deny)  | unique)
    ' "$dst" > "$tmp"; then
    mv "$tmp" "$dst"; ok "Safety rules added."
  else
    rm -f "$tmp"; warn "Could not add the safety rules."
  fi
}

eh_status_line() {
  say ""
  say "${BOLD}3. A status line.${NC}"
  say "A two-line bar at the bottom of Claude Code showing the folder you are"
  say "in, the git branch, the model, how full Claude's memory of this"
  say "conversation is, and what the session has cost so far. Handy for"
  say "noticing when a conversation is getting too long."
  local has_script="no" has_setting="no"
  [ -f "$HOME/.claude/statusline.sh" ] && has_script="yes"
  [ -n "$(jq -r '.statusLine // empty' "$HOME/.claude/settings.json" 2>/dev/null || true)" ] && has_setting="yes"
  if [ "$has_setting" = "yes" ]; then
    ok "You already have a status line set up; leaving it."
    return 0
  fi
  eh_offer statusline "Install the status line, sir?" || return 0
  if [ "$has_script" = "no" ]; then
    if eh_fetch claude/statusline.sh "$HOME/.claude/statusline.sh"; then
      chmod +x "$HOME/.claude/statusline.sh"
    else
      warn "Could not download the status line script."; return 0
    fi
  fi
  eh_settings_apply '.statusLine = {"type": "command", "command": "~/.claude/statusline.sh"}' \
    && ok "Status line installed. It appears the next time you start Claude Code."
}

eh_house_rules() {
  say ""
  say "${BOLD}4. House rules for Claude.${NC}"
  if [ -s "$HOME/.claude/CLAUDE.md" ]; then
    ok "You already have house rules in ~/.claude/CLAUDE.md; leaving them."
    return 0
  fi
  say "~/.claude/CLAUDE.md is read at the start of every Claude Code session on"
  say "this machine. Ours is a short starter: keep all work under"
  say "~/agentProjects, make every project a git repository and keep secrets"
  say "out of it, how templates work, and why conversations are kept. There is"
  say "a section at the end for your own rules."
  eh_offer claude-md "Install the starter house rules, sir?" || return 0
  if eh_fetch claude/CLAUDE.md "$HOME/.claude/CLAUDE.md"; then
    ok "Starter house rules written to ~/.claude/CLAUDE.md."
  else
    warn "Could not download the starter house rules."
  fi
}

eh_tmux_conf() {
  say ""
  say "${BOLD}5. tmux settings.${NC}"
  if [ -f "$HOME/.tmux.conf" ]; then
    ok "You already have ~/.tmux.conf; leaving it."
  else
    say "tmux keeps Claude sessions running when you close the window or your"
    say "phone disconnects. Our settings turn on the mouse, longer scrollback,"
    say "copy and paste that works with your computer's clipboard, a cheat"
    say "sheet in the status bar, and sessions that come back after a reboot."
    eh_offer tmux "Install the tmux settings, sir?" || return 0
    if eh_fetch claude/tmux.conf "$HOME/.tmux.conf"; then
      ok "Installed ~/.tmux.conf."
    else
      warn "Could not download tmux.conf."; return 0
    fi
  fi
  # The standard tmux.conf ends by loading the tmux plugin manager (TPM).
  # Without it tmux prints an error at start-up.
  if grep -q 'tmux/plugins/tpm/tpm' "$HOME/.tmux.conf" 2>/dev/null \
     && [ ! -d "$HOME/.tmux/plugins/tpm" ]; then
    if git clone -q https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"; then
      ok "Installed the tmux plugin manager. Inside tmux, press the prefix then"
      ok "capital I once to fetch the plugins (session restore after reboot)."
    else
      warn "Could not download the tmux plugin manager; tmux will warn at start-up."
    fi
  fi
}

eh_skills() {
  say ""
  say "${BOLD}6. Two shortcuts for Claude (skills).${NC}"
  say "  /newProject <name>   makes a new project folder under ~/agentProjects,"
  say "                       set up as a git repository, with its aliases"
  say "  /refreshAliases      rebuilds the cc- shortcuts after you add folders"
  local s need=""
  for s in newProject refreshAliases; do
    [ -f "$HOME/.claude/skills/$s/SKILL.md" ] || need="$need $s"
  done
  if [ -z "$need" ]; then ok "Both are already installed."; return 0; fi
  eh_offer skills "Install these skills, sir?" || return 0
  for s in $need; do
    mkdir -p "$HOME/.claude/skills/$s"
    if eh_fetch "claude/skills/$s/SKILL.md" "$HOME/.claude/skills/$s/SKILL.md"; then
      ok "Installed /$s."
    else
      rmdir "$HOME/.claude/skills/$s" 2>/dev/null || true
      warn "Could not download the $s skill."
    fi
  done
}

eh_claude_setup() {
  say ""
  say "${BOLD}Now a few recommended settings for Claude Code.${NC} I will explain"
  say "each one and ask before changing anything. Nothing you already have is"
  say "replaced, and the first change keeps a backup of your settings file."
  say ""
  eh_install_cli_tools
  mkdir -p "$HOME/.claude/skills"
  # Where the standard files came from, so Claude Doctor can fetch fresh
  # copies later without the address being baked into the template.
  printf '%s\n' "$EH_INSTALL_RAW" > "$HOME/.claude/install-source"

  if ! command -v jq >/dev/null 2>&1; then
    warn "jq is missing, so I cannot safely edit settings.json. Skipping items 1 to 3."
  else
    local std
    std="$(mktemp "${TMPDIR:-/tmp}/eh-std.XXXXXX")"
    if eh_fetch claude/settings.json "$std"; then
      eh_setting_retention
      eh_setting_permissions "$std"
      eh_status_line
    else
      warn "Could not download the standard settings. Skipping items 1 to 3."
    fi
    rm -f "$std"
  fi
  eh_house_rules
  eh_tmux_conf
  eh_skills
  say ""
  say "Claude Doctor goes through all of this again with you the first time"
  say "you open it, and can change any of it."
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
  say "repository, and offers the four templates we recommend for every machine:"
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
    say ""
    case "$t" in
      go)
        say "${BOLD}go${NC}: type 'go' to jump to any project or tmux window by name,"
        say "instead of remembering folders. Also bound to prefix then g in tmux." ;;
      adopt-template)
        say "${BOLD}adopt-template${NC}: copies a template from the clean copy into your"
        say "workspace and notes where it came from, so improvements can be sent"
        say "back. Needed for the next two." ;;
      securityOfficer)
        say "${BOLD}securityOfficer${NC}: a Claude project that works through security"
        say "advisories for the tools on this machine, one at a time, and asks"
        say "before changing anything." ;;
      claudeDoctor)
        say "${BOLD}claudeDoctor${NC}: Claude Doctor, a Claude project for Claude Code"
        say "itself. Open it when something misbehaves; the first time, it gives"
        say "you a short tour of everything this script set up." ;;
    esac
    if ! eh_offer "template-$t" "Install $t, sir?"; then
      if ! grep -q "^$t " "$HOME/.claude/templates-adopted" 2>/dev/null; then
        printf '%s skipped %s declined during install\n' "$t" "$(date +%Y-%m-%d)" >> "$HOME/.claude/templates-adopted"
      fi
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

# --------------------------------------------------------------------------
# Last step: hand over to Claude Doctor
#
# Called as the very last line of each bootstrap. Starts Claude Code in
# ~/agentProjects/claudeDoctor with an opening message, so the doctor's
# first-visit tour finishes the setup: anything declined above, a backup
# for conversations, and a checkup. exec replaces this script, so nothing
# may follow the call. When they quit Claude they are back in their shell.
# --------------------------------------------------------------------------
eh_launch_doctor() {
  local dir="$HOME/agentProjects/claudeDoctor" claude_bin
  claude_bin="$(command -v claude 2>/dev/null || true)"
  [ -z "$claude_bin" ] && [ -x "$HOME/.local/bin/claude" ] && claude_bin="$HOME/.local/bin/claude"
  if [ ! -f "$dir/CLAUDE.md" ] || [ -z "$claude_bin" ]; then
    say "Claude Doctor is not installed yet, so we finish here. Once your"
    say "templates are connected, re-run this script and it will take you there."
    return 0
  fi
  say ""
  say "${BOLD}Last step: Claude Doctor.${NC} I will open Claude Code in your doctor's"
  say "folder. It gives you a short tour of what we just set up, offers again"
  say "anything you said no to, helps you set up a backup of your"
  say "conversations, and checks everything works."
  say ""
  say "The first time Claude Code opens, it asks you to sign in to your Claude"
  say "account in the browser. When you are finished with the doctor, type"
  say "/exit to come back to this terminal, then paste the line in your"
  say "clipboard (source ~/.bashrc) to load your new shortcuts."
  say ""
  if ! confirm "Open Claude Doctor now, sir?"; then
    say "Whenever you are ready:  cd ~/agentProjects/claudeDoctor && claude"
    return 0
  fi
  cd "$dir" || return 0
  exec "$claude_bin" "I just finished running the install script on this machine. Please start the first-visit tour and help me finish the setup." </dev/tty >/dev/tty 2>&1
}
