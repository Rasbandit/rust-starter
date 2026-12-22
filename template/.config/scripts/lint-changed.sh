#!/usr/bin/env bash
# Clippy on the crates changed on this branch: committed since the merge base with origin/main,
# staged, unstaged or untracked. Used by the Claude Code Stop hook; not by a git
# hook (a cold target/ in each worktree makes clippy take minutes).
# A change to a shared file (root Cargo.toml or Cargo.lock, lints, clippy.toml, .config/,
# rust-toolchain.toml) can affect every crate:
#   lint-changed.sh                  lints the changed crates only and says to run `just lint`
#   lint-changed.sh --shared-all     lints the whole workspace instead
# Without origin/main, --shared-all lints the whole workspace. Exits 1 when clippy fails.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
features=() features_var=lint_changed_features
# shellcheck source=SCRIPTDIR/lint-features.sh
source .config/scripts/lint-features.sh
# Without origin/main there is no branch to compare: --shared-all lints the workspace.
if ! base=$(git merge-base HEAD origin/main 2>/dev/null); then
  if [[ ${1:-} == --shared-all ]]; then
    echo "lint-changed: no origin/main: cargo clippy --workspace" >&2
    exec cargo clippy --workspace --no-deps --all-targets "${features[@]}" --locked -- -D warnings >&2
  fi
  base=$(git rev-parse HEAD)
fi
named=""
changed=$({
  git diff --name-only "$base"
  git ls-files --others --exclude-standard
} | sort -u)
[[ -n $changed ]] || exit 0
shared=$(grep -E '^(Cargo\.(toml|lock)|clippy\.toml|lints\.toml|rust-toolchain\.toml|\.config/)' <<<"$changed" || true)
if [[ -n $shared && ${1:-} == --shared-all ]]; then
  set -- --workspace
  named=" --workspace"
else
  [[ -z $shared ]] || echo "lint-changed: shared files changed ($(tr '\n' ' ' <<<"$shared")): run 'just lint' before you push" >&2
  set --
  # A root package (manifest at the top) owns src/, tests/, benches/, examples/ and build.rs.
  # `-p` takes the package id: a dependency may have the same name as a crate here.
  while read -r name id dir; do
    if [[ $dir == Cargo.toml ]]; then pattern='^(src|tests|benches|examples)/|^build\.rs$'; else pattern="^$dir/"; fi
    grep -qE "$pattern" <<<"$changed" && set -- "$@" -p "$id" && named+=" -p $name"
  done < <(cargo metadata --no-deps --format-version 1 \
    | jq -r --arg root "$PWD/" '.packages[] | "\(.name) \(.id) \(.manifest_path | ltrimstr($root) | rtrimstr("/Cargo.toml"))"')
  (($#)) || exit 0
fi
echo "lint-changed: cargo clippy$named" >&2
cargo clippy "$@" --no-deps --all-targets "${features[@]}" --locked -- -D warnings >&2
