#!/usr/bin/env bash
# Names the tools the recipes need and this machine lacks, each with a way to get it. Never fails:
# only lefthook is needed to install the hooks, and CI brings its own tools.
set -euo pipefail
while read -r tool how; do
  command -v "$tool" >/dev/null || echo "missing: $tool ($how)"
done <<'TOOLS'
lefthook https://lefthook.dev/installation
gitleaks https://github.com/gitleaks/gitleaks/releases
jq your package manager
npx Node.js, for the copy detector
uv https://docs.astral.sh/uv, for the coverage floor and copier
actionlint https://github.com/rhysd/actionlint/releases
typos cargo install --locked typos-cli
cargo-deny cargo install --locked cargo-deny
cargo-shear cargo install --locked cargo-shear
cargo-nextest cargo install --locked cargo-nextest
cargo-llvm-cov cargo install --locked cargo-llvm-cov
TOOLS
