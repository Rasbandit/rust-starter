#!/usr/bin/env bash
# Debt mode: adopt the strict lints in an existing project. Every clippy, rustc and rustdoc lint
# the code fails today is appended to lints.toml as "allow" with its hit count; lints already
# listed there are kept. Then `just lint` and `just doc` pass and each debt line can be paid off
# one at a time. Advisories cargo-deny reports are printed for deny.toml, not written.
set -euo pipefail
cd "$(dirname "$0")/../.."
features=()
# shellcheck source=SCRIPTDIR/lint-features.sh
source .config/scripts/lint-features.sh
.config/scripts/lints.sh
# Every lint is capped at warn, so all crates build and all hits come out in one pass. The cap is
# passed to clippy-driver and rustdoc only, so dependencies keep the fingerprints `just lint`
# uses and are not rebuilt. Both feature passes run, like `just lint`.
json() {
  export CARGO_BUILD_WARNINGS=allow
  cargo clippy --workspace --all-targets "${features[@]}" --message-format=json -q -- --cap-lints=warn
  cargo clippy --workspace --all-targets --message-format=json -q -- --cap-lints=warn
  RUSTDOCFLAGS="--cap-lints=warn" cargo doc --workspace --no-deps "${features[@]}" --message-format=json -q
}
hits=$(json 2>/dev/null \
  | jq -r 'select(.reason == "compiler-message" and .message.level == "warning" and .message.code != null)
      | .message as $m | $m.spans[] | select(.is_primary)
      | "\($m.code.code) \(.file_name):\(.line_start):\(.column_start)"' \
  | sort -u | cut -d' ' -f1 | sort | uniq -c)
# Lints with a threshold in clippy.toml: allowing one turns it off entirely, which is looser than
# the threshold the project may have enforced before adoption.
declare -A threshold=(
  [fn_params_excessive_bools]=max-fn-params-bools [struct_excessive_bools]=max-struct-bools
  [too_many_arguments]=too-many-arguments-threshold [too_many_lines]=too-many-lines-threshold
  [cognitive_complexity]=cognitive-complexity-threshold [type_complexity]=type-complexity-threshold
  [large_enum_variant]=enum-variant-size-threshold [trivially_copy_pass_by_ref]=trivial-copy-size-limit
)
while read -r count code; do
  [[ -n ${code:-} ]] || continue
  key=$(sed -E 's/^clippy::/clippy./; t; s/^rustdoc::/rustdoc./; t; s/^/rust./' <<<"$code")
  grep -q "^$key " lints.toml && continue
  echo "$key = \"allow\" # $count" >> lints.toml
  name=${key#clippy.}
  if [[ $key == clippy.* && -n ${threshold[$name]:-} ]]; then
    echo "debt: WARNING $key is tuned by '${threshold[$name]}' in clippy.toml; allowing it turns it off." >&2
    echo "debt:   Prefer setting '${threshold[$name]}' to the value you enforced before, and delete the line." >&2
  fi
done <<<"$hits"
.config/scripts/lints.sh
echo "debt: $(grep -cE '^[a-z]' lints.toml || true) lints listed in lints.toml" >&2
if command -v cargo-deny >/dev/null && ! just deny >/dev/null 2>&1; then
  ids=$(just deny 2>&1 | grep -oE 'RUSTSEC-[0-9]{4}-[0-9]{4}' | sort -u || true)
  echo "debt: just deny fails. Upgrade what you can; for an advisory you accept, add to deny.toml" >&2
  echo "debt: (a table there replaces the template's, so keep yanked = \"deny\"):" >&2
  echo "[advisories]" >&2
  echo 'yanked = "deny"' >&2
  echo "ignore = [" >&2
  while read -r id; do [[ -n $id ]] && echo "  { id = \"$id\", reason = \"debt: why it is safe here\" }," >&2; done <<<"$ids"
  echo "]" >&2
fi
