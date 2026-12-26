#!/bin/sh
# Install or sync the local-toolkit Agent Skill on macOS / Linux / Git Bash / WSL.
# Usage: sh ./scripts/install.sh [--agent agents|antigravity|claude|codex|cursor|all] [--target <dir>] [--link] [--skip-smoke]

set -eu

AGENT="agents"
TARGET_PATH=""
USE_LINK=0
SKIP_SMOKE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --agent)
      if [ $# -lt 2 ]; then
        printf 'Missing value for --agent\n' >&2
        exit 2
      fi
      shift
      AGENT="$1"
      ;;
    --target)
      if [ $# -lt 2 ]; then
        printf 'Missing value for --target\n' >&2
        exit 2
      fi
      shift
      TARGET_PATH="$1"
      ;;
    --link) USE_LINK=1 ;;
    --skip-smoke) SKIP_SMOKE=1 ;;
    *)
      printf 'Unknown argument: %s\n' "$1" >&2
      exit 2
      ;;
  esac
  shift
done

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(dirname -- "$SCRIPT_DIR")"
SOURCE_DIR="$REPO_ROOT/skills/local-toolkit"

if [ ! -f "$SOURCE_DIR/SKILL.md" ]; then
  printf 'Skill source not found at %s\n' "$SOURCE_DIR" >&2
  exit 1
fi

install_one() {
  _dest="$1"
  case "$_dest" in
    /) ;;
    */) _dest="${_dest%/}" ;;
  esac
  _parent="$(dirname -- "$_dest")"
  mkdir -p "$_parent"
  if [ -L "$_dest" ]; then
    rm -f "$_dest"
  else
    rm -rf "$_dest"
  fi
  if [ "$USE_LINK" -eq 1 ]; then
    ln -s "$SOURCE_DIR" "$_dest"
    printf 'Linked: %s -> %s\n' "$_dest" "$SOURCE_DIR"
  else
    cp -R "$SOURCE_DIR" "$_dest"
    chmod +x "$_dest/scripts/probe.sh" 2>/dev/null || true
    printf 'Installed: %s\n' "$_dest"
  fi
}

FIRST_DEST=""
if [ -n "$TARGET_PATH" ]; then
  install_one "$TARGET_PATH"
  FIRST_DEST="$TARGET_PATH"
else
  case "$AGENT" in
    agents|antigravity)
      FIRST_DEST="$HOME/.agents/skills/local-toolkit"
      install_one "$FIRST_DEST"
      ;;
    claude)
      FIRST_DEST="$HOME/.claude/skills/local-toolkit"
      install_one "$FIRST_DEST"
      ;;
    codex)
      FIRST_DEST="$HOME/.codex/skills/local-toolkit"
      install_one "$FIRST_DEST"
      ;;
    cursor)
      FIRST_DEST="$HOME/.cursor/skills/local-toolkit"
      install_one "$FIRST_DEST"
      ;;
    all)
      FIRST_DEST="$HOME/.agents/skills/local-toolkit"
      install_one "$HOME/.agents/skills/local-toolkit"
      install_one "$HOME/.claude/skills/local-toolkit"
      install_one "$HOME/.codex/skills/local-toolkit"
      install_one "$HOME/.cursor/skills/local-toolkit"
      ;;
    *)
      printf 'Unsupported --agent value: %s\n' "$AGENT" >&2
      exit 2
      ;;
  esac
fi

if [ "$SKIP_SMOKE" -eq 0 ] && [ -n "$FIRST_DEST" ]; then
  printf 'Running post-install smoke check: %s/scripts/probe.sh --no-cache\n' "$FIRST_DEST"
  _out="$(sh "$FIRST_DEST/scripts/probe.sh" --no-cache)"
  case "$_out" in
    *'"schema":1'*) printf 'Smoke check passed.\n' ;;
    *)
      printf 'Unexpected probe output: %s\n' "$_out" >&2
      exit 1
      ;;
  esac
fi
