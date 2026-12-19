#!/usr/bin/env bash
# Conventional commit subject, at most 50 characters.
# Usage: commit-msg.sh FILE              check the message in FILE (the commit-msg hook; merge,
#                                        revert and fixup subjects pass)
#        commit-msg.sh --range BASE HEAD  check every non-merge commit in BASE..HEAD (CI)
# Dependabot subjects (`build(deps): bump ...`, set in dependabot.yml) may be longer.
set -euo pipefail
check() {
  local re='^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([a-z0-9_-]+\))?!?: [^ ].*'
  if [[ ! $1 =~ $re ]] || { ((${#1} > 50)) && [[ ! $1 =~ ^build\(deps(-dev)?\):\ bump\  ]]; }; then
    echo "bad commit subject (want 'type(scope)?: summary', at most 50 chars): $1" >&2
    return 1
  fi
}
if [[ ${1:-} == --range ]]; then
  fail=0
  while IFS= read -r subject; do check "$subject" || fail=1; done < <(git log --no-merges --format=%s "$2..$3")
  exit "$fail"
fi
subject=$(head -n1 "$1")
case "$subject" in Merge\ * | Revert\ * | fixup!\ * | squash!\ *) exit 0 ;; esac
check "$subject"
