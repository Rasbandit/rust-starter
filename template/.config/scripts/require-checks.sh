#!/usr/bin/env bash
# Marks this project's CI checks as required on the default branch of a NEW GitHub repo, with a
# ruleset (so a pull request cannot merge while a check is red or missing). Run it once, right
# after creating the repo and pushing the first CI run. It refuses a repo that is older than a
# week or already has a ruleset or branch protection: changing those is a decision for the owner,
# not a script.
# Usage: .config/scripts/require-checks.sh OWNER/REPO [--job NAME] [--dry-run]
#   --job      the job in .github/workflows/rust-starter.yml that calls rust-ci.yml (default: rust)
#   --dry-run  print the ruleset it would create, change nothing
# Needs gh and jq, gh logged in with admin rights on the repo.
set -euo pipefail
cd "$(dirname "$0")/../.."
repo="" job=rust dry=0
while (($#)); do
  case "$1" in
    --job) job=$2; shift 2 ;;
    --dry-run) dry=1; shift ;;
    -*) echo "require-checks: unknown option $1" >&2; exit 2 ;;
    *) repo=$1; shift ;;
  esac
done
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "usage: .config/scripts/require-checks.sh OWNER/REPO [--job NAME] [--dry-run]" >&2; exit 2; }
command -v gh >/dev/null || { echo "require-checks: gh is not installed" >&2; exit 2; }
created=$(gh api "repos/$repo" --jq .created_at)
branch=$(gh api "repos/$repo" --jq .default_branch)
age=$(( $(date +%s) - $(date -d "$created" +%s) ))
if ((age > 7 * 24 * 3600)); then
  echo "require-checks: $repo is not a new repo (created $created); set required checks by hand" >&2
  exit 1
fi
if [[ $(gh api "repos/$repo/rulesets" --jq length) != 0 ]]; then
  echo "require-checks: $repo already has a ruleset; not touching it" >&2
  exit 1
fi
# 404 means no protection; any other failure (no rights, no network) stops here.
if probe=$(gh api "repos/$repo/branches/$branch/protection" 2>&1); then
  echo "require-checks: $branch on $repo already has branch protection; not touching it" >&2
  exit 1
elif [[ $probe != *"HTTP 404"* ]]; then
  echo "require-checks: cannot read branch protection on $repo: $probe" >&2
  exit 1
fi
# The jobs of rust-ci.yml, as GitHub names them when rust-starter.yml's job "$job" calls it.
# scope too: when it fails, the jobs that need it are skipped, and a skipped check passes.
# docker only when rust-starter.yml turns that job on.
jobs=(scope check msrv coverage commits secrets)
grep -qsE '^[[:space:]]+docker: true' .github/workflows/rust-starter.yml && jobs+=(docker)
# 15368 is the GitHub Actions app, so only a run of this repo's workflow can satisfy a check.
ruleset=$(printf '%s\n' "${jobs[@]}" | jq -R . | jq -s --arg job "$job" '{
  name: "required checks",
  target: "branch",
  enforcement: "active",
  conditions: { ref_name: { include: ["~DEFAULT_BRANCH"], exclude: [] } },
  rules: [{
    type: "required_status_checks",
    parameters: {
      strict_required_status_checks_policy: false,
      required_status_checks: [.[] | { context: "\($job) / \(.)", integration_id: 15368 }]
    }
  }]
}')
if ((dry)); then
  echo "$ruleset"
  exit 0
fi
gh api -X POST "repos/$repo/rulesets" --input - <<<"$ruleset" >/dev/null
echo "require-checks: $repo now requires $(jq -r '[.rules[0].parameters.required_status_checks[].context] | join(", ")' <<<"$ruleset") on $branch"
