#!/usr/bin/env bash
# Debt mode: adopt the strict lints in an existing project. Every lint the code fails today is
# appended to lints.toml as "allow" with its hit count; lints already listed there are kept.
# Then `just lint` passes and each debt line can be paid off one at a time.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/lints.sh
# Cap every lint at warn so all crates build and all hits are reported in one pass.
hits=$(RUSTFLAGS="--cap-lints=warn" CARGO_BUILD_WARNINGS=allow \
  cargo clippy --workspace --all-targets --all-features --message-format=json -q 2>/dev/null \
  | jq -r 'select(.reason == "compiler-message" and .message.level == "warning" and .message.code != null)
      | .message as $m | $m.spans[] | select(.is_primary)
      | "\($m.code.code) \(.file_name):\(.line_start):\(.column_start)"' \
  | sort -u | cut -d' ' -f1 | sort | uniq -c)
while read -r count code; do
  [[ -n ${code:-} ]] || continue
  key=$(sed -E 's/^clippy::/clippy./; t; s/^/rust./' <<<"$code")
  grep -q "^$key " lints.toml || echo "$key = \"allow\" # $count" >> lints.toml
done <<<"$hits"
scripts/lints.sh
echo "debt: $(grep -cE '^[a-z]' lints.toml || true) lints listed in lints.toml" >&2
