#!/usr/bin/env bash
# Conventional commit subject, at most 50 characters. Merge, revert and fixup commits pass.
# Usage: commit-msg.sh FILE              check the message in FILE (the commit-msg hook)
#        commit-msg.sh --range BASE HEAD  check every commit in BASE..HEAD (CI)
set -euo pipefail
check() {
  case "$1" in Merge\ * | Revert\ * | fixup!\ * | squash!\ *) return 0 ;; esac
  local re='^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([a-z0-9_-]+\))?!?: [^ ].*'
  if [[ ! $1 =~ $re ]] || ((${#1} > 50)); then
    echo "bad commit subject (want 'type(scope)?: summary', at most 50 chars): $1" >&2
    return 1
  fi
}
if [[ ${1:-} == --range ]]; then
  fail=0
  while IFS= read -r subject; do check "$subject" || fail=1; done < <(git log --no-merges --format=%s "$2..$3")
  exit "$fail"
fi
check "$(head -n1 "$1")"
