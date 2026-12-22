#!/usr/bin/env bash
# The project's own GitHub workflows and actions: valid (actionlint), and every action pinned to a
# commit SHA, since whoever controls a tag can move it to other code. Dependabot updates the SHAs.
# A docker:// action needs a digest. Usage: workflows-check.sh [DIR] (default: this project)
# Without actionlint it warns and checks the pins only; CI has it.
set -euo pipefail
cd "${1:-$(dirname "$0")/../..}"
shopt -s nullglob
workflows=(.github/workflows/*.yml .github/workflows/*.yaml)
files=("${workflows[@]}" .github/actions/*/action.yml .github/actions/*/action.yaml)
((${#files[@]})) || exit 0
fail=0
loose=$(grep -HnE '^\s*(- )?["'\'']?uses["'\'']?:' "${files[@]}" \
  | grep -vE 'uses["'\'']?:\s*["'\'']?(\./[^ ]*|[^@ ]+@[0-9a-f]{40}|docker://[^@ ]+@sha256:[0-9a-f]{64})["'\'']?(\s|$)' || true)
if [[ -n $loose ]]; then
  echo "workflows: pin these to a commit SHA, with the version in a comment (uses: owner/name@<sha> # v1):" >&2
  echo "$loose" >&2
  fail=1
fi
if ! command -v actionlint >/dev/null; then
  [[ ${CI:-} != true ]] || { echo "workflows: actionlint is not installed" >&2; exit 1; }
  echo "workflows: actionlint is not installed, only the pins were checked (CI checks the rest)" >&2
elif ((${#workflows[@]})); then
  # Not shellcheck and pyflakes: actionlint runs them only where they are installed, so a clean
  # check here could fail there.
  actionlint -shellcheck= -pyflakes= "${workflows[@]}" >&2 || fail=1
fi
exit "$fail"
