#!/usr/bin/env bash
# Stop hook: lint only the crates changed on this branch (committed since the merge base with
# origin/main, staged, unstaged or untracked). A change to a shared config lints the workspace.
# Reads the hook JSON on stdin; uses its cwd, so sibling worktrees lint themselves.
set -euo pipefail
command -v jq >/dev/null || { echo "lint-changed: jq is not installed" >&2; exit 2; }
input=$(cat)
[[ $(jq -r '.stop_hook_active // false' <<<"$input") == true ]] && exit 0
cd "$(jq -r '.cwd // "."' <<<"$input")"
cd "$(git rev-parse --show-toplevel)"
base=$(git merge-base HEAD origin/main 2>/dev/null || git rev-parse HEAD)
changed=$({
  git diff --name-only "$base"
  git ls-files --others --exclude-standard
} | sort -u)
[[ -n $changed ]] || exit 0
if grep -qE '^(Cargo\.(toml|lock)|clippy\.toml|lints\.toml|rust-toolchain\.toml|\.config/)' <<<"$changed"; then
  set -- --workspace
else
  set --
  while read -r name dir; do
    grep -q "^$dir/" <<<"$changed" && set -- "$@" -p "$name"
  done < <(cargo metadata --no-deps --format-version 1 \
    | jq -r --arg root "$PWD/" '.packages[] | "\(.name) \(.manifest_path | ltrimstr($root) | rtrimstr("/Cargo.toml"))"')
  (($#)) || exit 0
fi
echo "lint-changed: cargo clippy $*" >&2
cargo clippy "$@" --no-deps --all-targets --all-features -- -D warnings >&2 || exit 2
