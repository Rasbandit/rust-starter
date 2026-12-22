#!/usr/bin/env bash
# The project-owned files that must stay wired to the starter. copier never edits them, so a
# project rendered before they existed, or one adopting the starter, fixes them by hand:
# - justfile imports .config/starter.just (else `just check` runs stale or no starter gates)
# - AGENTS.md or CLAUDE.md links docs/starter/rules.md (else agents never read the rules)
# - .gitignore ignores .env.local and .env.*.local (each person's secrets live there)
# - the starter's git hooks run: lefthook.yml extends .config/lefthook.yml, or the hooks in
#   core.hooksPath (default .githooks/) call .config/scripts/commit-msg.sh and gitleaks-staged.sh
# - no unchanged copy of a file an older starter wrote and this one retired (copier update
#   keeps retired paths, since a project may have made one its own, e.g. ci.yml)
# - outside CI: those hooks are installed in this clone, so they do run
# --hooks-path checks only the core.hooksPath hooks (`just setup` uses it).
# --hooks-installed checks only that the hooks are installed (the Claude Code SessionStart hook).
set -euo pipefail
cd "$(dirname "$0")/../.."
hooks=$(git config core.hooksPath || echo .githooks)
hooks_path_wired() {
  grep -qsF .config/scripts/commit-msg.sh "$hooks/commit-msg" \
    && grep -qsF .config/scripts/gitleaks-staged.sh "$hooks/pre-commit"
}
if [[ ${1:-} == --hooks-path ]]; then hooks_path_wired; exit; fi
fail=0
problem() { echo "wiring: $*" >&2; fail=1; }
# git runs what is in its hooks directory (core.hooksPath, or the one every worktree shares), and
# says nothing when that is empty or does not exist.
hooks_installed() {
  local h dir path
  dir=$(git rev-parse --git-path hooks)
  for h in pre-commit commit-msg pre-push; do
    grep -qsE 'lefthook|\.config/scripts/' "$dir/$h" && [[ -x $dir/$h ]] && continue
    # Hand-written hooks call the starter's scripts; those need no pre-push.
    [[ $h == pre-push ]] && hooks_path_wired && continue
    if path=$(git config core.hooksPath); then
      problem "the git hooks are not running: core.hooksPath is '$path', which has no $h hook from the starter. Run: git config --unset core.hooksPath && lefthook install"
    else
      problem "the git hooks are not installed (no $h). Run: lefthook install"
    fi
    return
  done
}
if [[ ${1:-} == --hooks-installed ]]; then hooks_installed; exit "$fail"; fi
[[ ${CI:-} == true ]] || hooks_installed
grep -qsE "^import [\"']\.config/starter\.just[\"']" justfile \
  || problem "justfile must contain: import '.config/starter.just' (see the starter's template/justfile)"
grep -qs 'docs/starter/rules.md' AGENTS.md CLAUDE.md \
  || problem "link docs/starter/rules.md from AGENTS.md (or import it in CLAUDE.md)"
for f in .env.local .env.production.local; do
  git check-ignore -q "$f" || problem ".gitignore must ignore $f (add .env.local and .env.*.local)"
done
grep -qsE '^[^#]*\.config/lefthook\.yml' lefthook.yml || hooks_path_wired \
  || problem "lefthook.yml must extend .config/lefthook.yml (extends: [.config/lefthook.yml]), or $hooks/commit-msg and $hooks/pre-commit must call .config/scripts/commit-msg.sh and .config/scripts/gitleaks-staged.sh"
# Retired paths (also in the starter's copier.yml _exclude): the git blob id of each old
# release's copy, with the pinned reusable-workflow reference normalized.
retired=(
  "8de186461695343a56f87e43af22e46af46d52c5 .github/workflows/ci.yml" # ea66d1c
  "464767ad7a13bcbdc2d62a30fd64f49b565be3bf .github/workflows/ci.yml" # 1eebbc8
  "178d572ddddb500690f805291b705fdf457e8061 scripts/commit-msg.sh"    # 1eebbc8
  "9059efb539d059005f507d2f1025e1cac5b47cab scripts/debt.sh"          # 1eebbc8
  "15a5ac7aa830077d0e56d11bdf8d43240152d0e1 scripts/lints.sh"         # 1eebbc8
)
for entry in "${retired[@]}"; do
  f=${entry#* }
  [[ -f $f ]] || continue
  id=$(sed -E 's#[^ ]+/\.github/workflows/rust-ci\.yml(@[0-9a-f]+)?#RUST_CI#g' "$f" | git hash-object --stdin)
  [[ $id == "${entry%% *}" ]] && problem "$f is an unchanged copy from an older starter, now replaced: git rm $f"
done
exit "$fail"
