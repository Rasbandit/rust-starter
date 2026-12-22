#!/usr/bin/env bash
# Sets up this project's GitHub repo and this clone: where CI runs, the git hooks, and an honest word
# on merge protection. It prints what it will change and asks first.
# Usage: setup-repo.sh [OWNER/REPO] [--heavy JSON] [--light JSON]
#   OWNER/REPO   default: the origin remote
#   --heavy      RUNNER_HEAVY, for the jobs that build, e.g. '["self-hosted","heavy"]'
#   --light      RUNNER_LIGHT, for the rest; default: the same as --heavy
# With neither, it keeps what is set; a public repo with nothing set gets "ubuntu-latest", which is
# free there. On a private repo GitHub's machines cost money, so you name the runner.
# Needs gh (logged in with admin rights on the repo), jq and just.
set -euo pipefail
cd "$(dirname "$0")/../.."
stop() { echo "setup-repo: $*" >&2; exit 1; }
repo="" heavy="" light=""
while (($#)); do
  case "$1" in
    --heavy) heavy=${2:?--heavy needs a value}; shift 2 ;;
    --light) light=${2:?--light needs a value}; shift 2 ;;
    -*) stop "unknown option $1" ;;
    *) repo=$1; shift ;;
  esac
done
[[ -n $repo ]] || repo=$(git remote get-url origin 2>/dev/null | sed -nE 's#^.*github\.com[:/]([^/]+/[^/]+)$#\1#p' | sed 's/\.git$//')
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || stop "no GitHub repo: name it (OWNER/REPO), or add it as the remote 'origin'"
private=$(gh api "repos/$repo" --jq .private) || stop "cannot read $repo"
current() { # current NAME: the repository's value, else its organization's, else empty
  local out
  if out=$(gh api "repos/$repo/actions/variables/$1" --jq .value 2>&1); then echo "$out"
  elif [[ $out != *"HTTP 404"* ]]; then stop "cannot read the variable $1 of $repo: $out"
  elif out=$(gh api "repos/$repo/actions/organization-variables?per_page=100" --jq ".variables[] | select(.name == \"$1\") | .value" 2>&1); then echo "$out"
  elif [[ $out != *"HTTP 422"* ]]; then stop "cannot read the organization variables of $repo: $out"; fi # 422: no organization
}
had_heavy=$(current RUNNER_HEAVY); had_light=$(current RUNNER_LIGHT)
default=""; [[ $private == true ]] || default='"ubuntu-latest"'
light=${light:-${heavy:-${had_light:-$default}}} heavy=${heavy:-${had_heavy:-$default}}
if [[ -z $heavy || -z $light ]]; then
  stop "$repo is private and has no runner set, so its CI stops with an error. Name one:
  your own machine:       just setup-repo --heavy '[\"self-hosted\",\"heavy\"]' --light '[\"self-hosted\",\"light\"]'
  GitHub's, paid minutes: just setup-repo --heavy '\"ubuntu-latest\"'"
fi
for v in "$heavy" "$light"; do
  jq -e 'type == "string" or (type == "array" and length > 0 and all(.[]; type == "string"))' <<<"$v" >/dev/null 2>&1 \
    || stop "$v is not a runner as JSON: want '\"ubuntu-latest\"' or '[\"self-hosted\",\"heavy\"]', quotes included"
done
changes=()
plan() { # plan NAME HAD WANT
  if [[ $2 == "$3" ]]; then echo "  $1 stays $3"; else echo "  $1: ${2:-not set} -> $3"; changes+=("$1"); fi
}
echo "setup-repo will do this:"
echo "on GitHub, $repo ($([[ $private == true ]] && echo private || echo public)), repository variables:"
plan RUNNER_HEAVY "$had_heavy" "$heavy"
plan RUNNER_LIGHT "$had_light" "$light"
if [[ $private == true && $heavy$light == *'"'@(ubuntu|windows|macos)-* ]]; then echo "  GitHub's machines cost money on a private repo"; fi
echo "in this clone:"
echo "  install the git hooks (just setup)"
answer=""
read -r -p "Go on? [y/N] " answer || true
[[ $answer == [yY] ]] || { echo; stop "nothing changed"; }
for name in "${changes[@]}"; do
  value=$heavy
  [[ $name == RUNNER_HEAVY ]] || value=$light
  gh variable set "$name" --repo "$repo" --body "$value" >/dev/null
  echo "set $name"
done
just setup
.config/scripts/require-checks.sh "$repo" --status
