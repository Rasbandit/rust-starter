#!/usr/bin/env bash
# Every library crate has a row in docs/shared-modules.md, the list people and agents read before
# they write a helper: a crate that is not there gets written twice. A row names it as crates/NAME
# (its folder) or `NAME`. Programs, and a package at the top of the repo, need none.
set -euo pipefail
cd "$(dirname "$0")/../.."
table=docs/shared-modules.md
[[ -f $table ]] || { echo "modules: $table is missing" >&2; exit 1; }
rows=$(grep '^|' "$table" || true)
missing=$(cargo metadata --no-deps --format-version 1 --offline \
  | jq -r --arg root "$PWD/" '.packages[]
      | select(any(.targets[]; any(.kind[]; test("lib|proc-macro"))))
      | "\(.name) \(.manifest_path | ltrimstr($root) | rtrimstr("/Cargo.toml"))"' \
  | while read -r name dir; do
      [[ $dir == Cargo.toml ]] && continue
      grep -qE "(^|[^A-Za-z0-9_/-])$dir([^A-Za-z0-9_-]|\$)|\`$name\`" <<<"$rows" || echo "  $dir"
    done)
[[ -z $missing ]] || { printf 'modules: add a row to %s (what it is for, what enforces it) for:\n%s\n' "$table" "$missing" >&2; exit 1; }
