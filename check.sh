#!/usr/bin/env bash
# Renders the template into a temp dir and runs every gate there.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
uvx copier copy --quiet --defaults --vcs-ref=HEAD -d project_name=demo "$here" "$out"
cd "$out"
git init -q && git add -A
export CARGO_BUILD_WARNINGS=deny
cargo generate-lockfile -q
just check
