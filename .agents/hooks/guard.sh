#!/usr/bin/env bash
# Claude Code PreToolUse hook for Clarify (.claude/settings.json); the payload arrives on stdin.
# guard.py prints a deny or ask decision, or nothing to allow the call. When the guard cannot run
# (no python3, or guard.py crashed), the call asks the owner instead of passing unchecked.
ask() {
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$1"
  exit 0
}
command -v python3 >/dev/null 2>&1 || ask "The Clarify guard cannot run because python3 was not found. Confirm this call yourself."
python3 "$(dirname "${BASH_SOURCE[0]}")/guard.py" "$@" || ask "The Clarify guard crashed. Confirm this call yourself and run make ai-config-check."
