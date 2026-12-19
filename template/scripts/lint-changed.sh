#!/usr/bin/env bash
# Clippy on the crates changed on this branch: committed since the merge base with origin/main,
# staged, unstaged or untracked. Used by the Claude Code Stop hook and the pre-push hook.
# A change to a shared file (root Cargo.toml or Cargo.lock, lints, clippy.toml, .config/,
# rust-toolchain.toml) can affect every crate:
#   lint-changed.sh                  lints the changed crates only and says to run `just lint`
#   lint-changed.sh --shared-all     lints the whole workspace instead
# Exits 1 when clippy fails.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
base=$(git merge-base HEAD origin/main 2>/dev/null || git rev-parse HEAD)
changed=$({
  git diff --name-only "$base"
  git ls-files --others --exclude-standard
} | sort -u)
[[ -n $changed ]] || exit 0
shared=$(grep -E '^(Cargo\.(toml|lock)|clippy\.toml|lints\.toml|rust-toolchain\.toml|\.config/)' <<<"$changed" || true)
if [[ -n $shared && ${1:-} == --shared-all ]]; then
  set -- --workspace
else
  [[ -z $shared ]] || echo "lint-changed: shared files changed ($(tr '\n' ' ' <<<"$shared")): run 'just lint' before you push" >&2
  set --
  while read -r name dir; do
    grep -q "^$dir/" <<<"$changed" && set -- "$@" -p "$name"
  done < <(cargo metadata --no-deps --format-version 1 \
    | jq -r --arg root "$PWD/" '.packages[] | "\(.name) \(.manifest_path | ltrimstr($root) | rtrimstr("/Cargo.toml"))"')
  (($#)) || exit 0
fi
echo "lint-changed: cargo clippy $*" >&2
cargo clippy "$@" --no-deps --all-targets --all-features --locked -- -D warnings >&2
