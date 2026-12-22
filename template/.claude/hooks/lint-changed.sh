#!/usr/bin/env bash
# Stop and SubagentStop hook: .config/scripts/lint-changed.sh from the hook's cwd, so sibling worktrees lint themselves.
# Reads the hook JSON on stdin. Exit 2 shows clippy's output to the agent.
set -euo pipefail
command -v jq >/dev/null || { echo "lint-changed: jq is not installed" >&2; exit 2; }
input=$(cat)
[[ $(jq -r '.stop_hook_active // false' <<<"$input") == true ]] && exit 0
cd "$(jq -r '.cwd // "."' <<<"$input")"
cd "$(git rev-parse --show-toplevel)"
.config/scripts/lint-changed.sh || exit 2
