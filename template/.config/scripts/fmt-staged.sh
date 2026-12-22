#!/usr/bin/env bash
# Pre-commit format check of the staged .rs files, as staged (not as in the working tree). rustfmt
# reads each on stdin, so it does not follow `mod` lines into the rest of the crate; `just fmt-check`
# (pre-push, CI) covers every file. Usage: fmt-staged.sh FILE...
set -euo pipefail
(($#)) || exit 0
cd "$(git rev-parse --show-toplevel)"
edition=$(sed -nE 's/^edition = "([0-9]+)".*/\1/p' Cargo.toml | head -n1)
# The real binary once, not rustup's proxy per file.
RUSTFMT=$(rustup which rustfmt 2>/dev/null || command -v rustfmt) || { echo "rustfmt is not installed: rustup component add rustfmt" >&2; exit 1; }
export RUSTFMT EDITION="${edition:-2024}"
# rustfmt --check exits 0 on a diff when it reads stdin, so its output decides.
# shellcheck disable=SC2016 # expanded by the inner bash
printf '%s\0' "$@" | xargs -0 -P 8 -n 1 bash -c '
  out=$(git show ":$1" | "$RUSTFMT" --check --edition "$EDITION" --color never 2>&1) && [[ -z $out ]] && exit 0
  printf "not formatted (run: cargo fmt --all): %s\n%s\n" "$1" "$out" >&2; exit 1' _
