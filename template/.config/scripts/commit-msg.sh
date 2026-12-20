#!/usr/bin/env bash
# Conventional commit subject, at most 50 characters.
# `git revert` subjects (`Revert "<valid subject>"`, and a revert of one: `Revert "Revert "...""`
# or newer git's `Reapply "..."`) pass.
# Usage: commit-msg.sh FILE              check the message in FILE (the commit-msg hook; merge
#                                        and fixup subjects pass)
#        commit-msg.sh --range BASE HEAD  check every non-merge commit in BASE..HEAD (CI); only
#                                        dependabot[bot] commits may exceed 50 chars
set -euo pipefail
check() { # check SUBJECT [AUTHOR]
  local re='^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([a-z0-9_-]+\))?!?: [^ ].*'
  # A revert of a valid subject passes, over 50 chars too, however many reverts deep.
  local inner=$1
  while [[ $inner =~ ^(Revert|Reapply)\ \"(.+)\"$ ]]; do inner=${BASH_REMATCH[2]}; done
  if [[ $inner != "$1" && $inner =~ $re ]]; then return 0; fi
  if [[ ! $1 =~ $re ]] || { ((${#1} > 50)) && [[ ${2:-} != "dependabot[bot]" ]]; }; then
    echo "bad commit subject (want 'type(scope)?: summary', at most 50 chars): $1" >&2
    return 1
  fi
}
if [[ ${1:-} == --range ]]; then
  fail=0
  while IFS=$'\t' read -r author subject; do check "$subject" "$author" || fail=1; done \
    < <(git log --no-merges --format=$'%an\t%s' "$2..$3")
  exit "$fail"
fi
subject=$(head -n1 "$1")
case "$subject" in Merge\ * | fixup!\ * | squash!\ *) exit 0 ;; esac
check "$subject"
