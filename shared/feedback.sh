# shellcheck shell=bash
# shared/feedback.sh - sourced at the very start of mac/bootstrap.sh and
# wsl/bootstrap.sh, before step 1.
#
# Two jobs:
#
#   1. Keep going on errors. eh_on_error is the ERR trap: it logs what failed
#      to ~/.10ofyou/install.log, tells the person in plain words, counts it,
#      and returns so the script carries on. If this machine already has a
#      feedback token, the error is also sent to the 10ofYou team.
#
#   2. Feedback at any prompt. Typing 1 or 0 at any question calls
#      eh_feedback_prompt, which asks what they want to say and sends it to
#      https://install.10ofyou.ai with the step they were on and the last
#      lines of the log.
#
# Sending needs a token. The first time, eh_get_token asks for a 6-digit code
# that a 10ofYou team member reads from the team authenticator (the same one
# Conduit uses), swaps it for a token, and saves it to
# ~/.config/10ofyou/install-token (mode 600) for every later run. Without a
# code, feedback is queued in ~/.10ofyou/feedback-queue/ and sent once a
# token exists.
#
# Relies on the caller's say ok warn err and BOLD/NC. bash 3.2 safe. Uses only
# curl, which every route into this script already needed.

EH_FEEDBACK_URL="${EH_FEEDBACK_URL:-https://install.10ofyou.ai}"
EH_INSTALL_VERSION="2026-12-11"
EH_STATE_DIR="$HOME/.10ofyou"
EH_LOG="$EH_STATE_DIR/install.log"
EH_QUEUE="$EH_STATE_DIR/feedback-queue"
EH_TOKEN_FILE="$HOME/.config/10ofyou/install-token"
EH_ERRORS=0
EH_CURRENT_STEP="${EH_CURRENT_STEP:-start}"
mkdir -p "$EH_STATE_DIR" "$EH_QUEUE" 2>/dev/null || true
printf '\n=== install run %s, %s ===\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$(uname -sm)" >> "$EH_LOG" 2>/dev/null || true

eh_log() { printf '%s  [%s]  %s\n' "$(date '+%H:%M:%S')" "$EH_CURRENT_STEP" "$*" >> "$EH_LOG" 2>/dev/null || true; }

# JSON string, escaped. Pure bash so it works before jq or python exist.
eh_json_str() {
  local s="$1"
  s="${s//\\/\\\\}"; s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"; s="${s//$'\r'/\\r}"; s="${s//$'\t'/\\t}"
  s="$(printf '%s' "$s" | tr -d '\000-\010\013\014\016-\037')"
  printf '"%s"' "$s"
}

eh_os_desc() {
  if [ "$(uname -s)" = "Darwin" ]; then
    printf 'macOS %s %s' "$(sw_vers -productVersion 2>/dev/null)" "$(uname -m)"
  elif grep -qi microsoft /proc/version 2>/dev/null; then
    printf 'WSL %s' "$(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-Linux}")"
  else
    printf '%s' "$(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-$(uname -sr)}")"
  fi
}

# On WSL, reuse a token the Windows installer already saved, if there is one.
eh_windows_token_file() {
  grep -qi microsoft /proc/version 2>/dev/null || return 1
  command -v cmd.exe >/dev/null 2>&1 || return 1
  local wp up
  wp="$(cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')"
  [ -n "$wp" ] || return 1
  up="$(wslpath -u "$wp" 2>/dev/null)" || return 1
  [ -s "$up/.10ofyou/install-token" ] || return 1
  printf '%s' "$up/.10ofyou/install-token"
}

eh_have_token() {
  [ -s "$EH_TOKEN_FILE" ] && return 0
  local wf
  if wf="$(eh_windows_token_file)"; then
    mkdir -p "$(dirname "$EH_TOKEN_FILE")"
    (umask 077; tr -d '\r\n' < "$wf" > "$EH_TOKEN_FILE")
    [ -s "$EH_TOKEN_FILE" ] && return 0
  fi
  return 1
}

# Reads one line from the terminal without the 1/0 feedback hook (we are
# already inside feedback; no recursion).
eh_read_line() {
  local prompt="$1" ans
  printf '%s  %s ' "${PFX:-[10ofYou]}" "$prompt" >&2
  IFS= read -r ans </dev/tty || ans=""
  printf '%s' "$ans"
}

eh_get_token() {
  eh_have_token && return 0
  say ""
  say "${BOLD}To send this to the 10ofYou team I need a one-time code.${NC}"
  say "A 10ofYou team member reads you a 6-digit code from the team"
  say "authenticator. You only do this once on this machine; after that I"
  say "remember it. Press Enter to skip; your note is saved and sent later."
  local tries=0 code label resp tok
  label=""
  [ -s "$HOME/.claude/templates-slug" ] && label="$(head -1 "$HOME/.claude/templates-slug" | tr -d '[:space:]')"
  if [ -z "$label" ]; then
    label="$(eh_read_line "Your name or company (so the team knows who this is):")"
  fi
  label="${label:-unknown} / $(hostname 2>/dev/null || echo host)"
  while [ $tries -lt 3 ]; do
    code="$(eh_read_line "6-digit code (Enter to skip):" | tr -d '[:space:]')"
    [ -z "$code" ] && return 1
    resp="$(curl -sS -m 20 -X POST "$EH_FEEDBACK_URL/api/token" \
      -H 'Content-Type: application/json' \
      -d "{\"code\":$(eh_json_str "$code"),\"label\":$(eh_json_str "$label"),\"host\":$(eh_json_str "$(hostname 2>/dev/null)")}" 2>&1)" || true
    tok="$(printf '%s' "$resp" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')"
    if [ -n "$tok" ]; then
      mkdir -p "$(dirname "$EH_TOKEN_FILE")"
      (umask 077; printf '%s\n' "$tok" > "$EH_TOKEN_FILE")
      ok "Connected. This machine can now send feedback to the 10ofYou team."
      eh_flush_queue
      return 0
    fi
    warn "$(printf '%s' "$resp" | sed -n 's/.*"error":"\([^"]*\)".*/\1/p')"
    tries=$((tries + 1))
  done
  warn "No luck with the code. Your note is saved and will be sent next time."
  return 1
}

# eh_post <json body>: 0 if the team received it.
eh_post() {
  local tok code
  tok="$(tr -d '\r\n' < "$EH_TOKEN_FILE" 2>/dev/null)"
  [ -n "$tok" ] || return 1
  code="$(curl -sS -m 20 -o /dev/null -w '%{http_code}' -X POST "$EH_FEEDBACK_URL/api/feedback" \
    -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' -d "$1" 2>/dev/null)" || return 1
  [ "$code" = "201" ]
}

eh_queue() {
  (umask 077; printf '%s\n' "$1" > "$EH_QUEUE/$(date +%Y%m%d%H%M%S)-$$-$RANDOM.json")
}

eh_flush_queue() {
  local f n=0
  eh_have_token || return 0
  for f in "$EH_QUEUE"/*.json; do
    [ -f "$f" ] || continue
    if eh_post "$(cat "$f")"; then rm -f "$f"; n=$((n + 1)); else break; fi
  done
  [ $n -gt 0 ] && ok "Sent $n saved note(s) to the team."
  return 0
}

# eh_send <kind> <message> [context]: send now if possible, else queue.
eh_send() {
  local kind="$1" msg="$2" ctx="${3:-}" body
  body="{\"kind\":$(eh_json_str "$kind"),\"message\":$(eh_json_str "$msg"),\"step\":$(eh_json_str "$EH_CURRENT_STEP"),\"os\":$(eh_json_str "$(eh_os_desc)"),\"host\":$(eh_json_str "$(hostname 2>/dev/null)"),\"version\":$(eh_json_str "$EH_INSTALL_VERSION"),\"context\":$(eh_json_str "$ctx")}"
  if eh_have_token && eh_post "$body"; then return 0; fi
  eh_queue "$body"
  return 1
}

# Called when someone types 1 or 0 at a prompt.
eh_feedback_prompt() {
  say ""
  say "${BOLD}Feedback for the 10ofYou team.${NC} A problem, a question, or something"
  say "confusing. I will include the step you are on and the last lines of"
  say "the install log, nothing else."
  say "Type or paste as much as you like, blank lines included. When"
  say "nothing new has come in for 5 seconds I will ask whether to send it."
  say "Press Enter now, before typing anything, to cancel."
  local msg="" line n=0 ans rc t0
  while :; do
    t0=$SECONDS
    IFS= read -r -t 5 line </dev/tty; rc=$?
    if [ $rc -eq 0 ]; then
      if [ $n -eq 0 ] && [ -z "$line" ]; then break; fi
      if [ $n -eq 0 ]; then msg="$line"; else msg="$msg
$line"; fi
      n=$((n + 1))
      continue
    fi
    # A timeout is >128 on new bash but 1 on the bash 3.2 Macs ship, the
    # same as end of input (Ctrl+D). Tell them apart by time waited.
    [ $rc -gt 128 ] || [ $((SECONDS - t0)) -ge 4 ] || break
    [ $n -eq 0 ] && continue
    printf '%s  %s? Send this (%s line(s))? y = send, n = keep typing:%s ' \
      "${PFX:-[10ofYou]}" "${YELLOW:-}" "$n" "${NC:-}" >&2
    IFS= read -r ans </dev/tty || ans="y"
    case "$ans" in
      [Yy]|[Yy][Ee][Ss]) break ;;
      [Nn]|[Nn][Oo]|"") say "Keep going; I will ask again after 5 quiet seconds." ;;
      *) msg="$msg
$ans"; n=$((n + 1)) ;;   # they were still typing: keep the line
    esac
  done
  if [ -z "$msg" ]; then say "Cancelled."; say ""; return 0; fi
  eh_log "feedback: $msg"
  eh_have_token || eh_get_token || true
  if eh_send feedback "$msg" "$(tail -n 30 "$EH_LOG" 2>/dev/null)"; then
    ok "Sent. Thank you; the team will see it shortly."
  else
    warn "Saved on this machine; it will be sent once it can be."
  fi
  say "Back to where we were."
  say ""
}

# eh_is_feedback_key <answer>: the answer means "send feedback".
eh_is_feedback_key() { case "$1" in 1|0) return 0 ;; esac; return 1; }

# The ERR trap. Never exits: reports and lets the script carry on.
eh_on_error() {
  local rc="$1" line="$2" cmd="$3"
  EH_ERRORS=$((EH_ERRORS + 1))
  eh_log "ERROR rc=$rc line=$line: $cmd"
  printf '%s  %s!%s  Something went wrong (step: %s). I noted it and will keep going.\n' \
    "${PFX:-[10ofYou]}" "${YELLOW:-}" "${NC:-}" "$EH_CURRENT_STEP" >&2
  printf '%s     Failed: %s\n' "${PFX:-[10ofYou]}" "$(printf '%s' "$cmd" | cut -c1-140)" >&2
  printf '%s     Type 1 at the next question to tell the team, if you like.\n' "${PFX:-[10ofYou]}" >&2
  # Only send automatically when the machine is already connected; never
  # stop to ask for a code in the middle of an error.
  if [ -s "$EH_TOKEN_FILE" ]; then
    eh_send error "Step '$EH_CURRENT_STEP' failed (exit $rc) at line $line: $cmd" \
      "$(tail -n 20 "$EH_LOG" 2>/dev/null)" >/dev/null 2>&1 || true
  fi
  return 0
}

# End of run: summary of problems, offer to send it.
eh_error_summary() {
  [ "$EH_ERRORS" -gt 0 ] || { eh_flush_queue; return 0; }
  say ""
  warn "$EH_ERRORS step(s) hit a problem during this run. Details: ~/.10ofyou/install.log"
  if [ -s "$EH_TOKEN_FILE" ]; then
    say "The team has already been sent each one."
  else
    say "You can send the details to the 10ofYou team now, so they can help."
    if confirm "Send the problem report, sir?"; then
      eh_get_token || true
      if eh_send summary "$EH_ERRORS problem(s) during install" "$(grep -E 'ERROR|feedback:' "$EH_LOG" | tail -n 40)"; then
        ok "Sent."
      else
        warn "Saved; it will be sent next time."
      fi
    fi
  fi
  eh_flush_queue
  say "Re-running the install is safe: it skips what is already done."
}
