#!/usr/bin/env bash
# Equity Hammer - universal Unix entry point.
#
# One command for Mac Terminal OR an already-open WSL/Ubuntu shell:
#
#   curl -fsSL https://install.10ofyou.ai/install.sh | bash
#
# It detects the OS and hands off to the matching Jarvis bootstrap:
#   macOS  -> mac/bootstrap.sh
#   Linux  -> wsl/bootstrap.sh   (works on WSL2 and on plain Ubuntu)
#
# Windows users who are still in PowerShell (no WSL open yet) use install.ps1
# instead; that shim sets up WSL and then calls THIS script inside it.

set -euo pipefail

# Served from our own site with caching off, so a fix is live the moment it is
# deployed. GitHub's copy (cached for up to 5 minutes) is the fallback.
BASE="${EH_BASE:-https://install.10ofyou.ai}"
ALT="https://raw.githubusercontent.com/equityhammer/install/main"

fetch() {  # fetch <path>: print the path of a temp file holding it
  local f; f="$(mktemp "${TMPDIR:-/tmp}/eh-install.XXXXXX")"
  if curl -fsSL "$BASE/$1" -o "$f" && head -1 "$f" | grep -q '^#!'; then echo "$f"; return 0; fi
  if curl -fsSL "$ALT/$1" -o "$f" && head -1 "$f" | grep -q '^#!'; then echo "$f"; return 0; fi
  rm -f "$f"; echo "10ofYou installer: could not download $1. Check the internet connection and try again." >&2
  return 1
}

os="$(uname -s)"
case "$os" in
  Darwin)
    f="$(fetch mac/bootstrap.sh)" && exec bash "$f"
    ;;
  Linux)
    f="$(fetch wsl/bootstrap.sh)" && exec bash "$f"
    ;;
  *)
    echo "Equity Hammer installer: unsupported OS '$os'." >&2
    echo "This installer supports macOS and Linux/WSL only." >&2
    exit 1
    ;;
esac
