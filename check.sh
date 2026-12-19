#!/usr/bin/env bash
# Renders the template into a temp dir and runs every gate there. Each gate is shown to accept
# the clean project and to reject a bad example. KEEP=1 keeps the temp dir.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d)
[[ -n ${KEEP:-} ]] || trap 'rm -rf "$out" "$out.old" "$out.min"' EXIT
shellcheck "$here"/check.sh "$here"/template/scripts/*.sh "$here"/template/.claude/hooks/*.sh
actionlint "$here"/.github/workflows/*.yml
jq -e . "$here"/.claude-plugin/marketplace.json "$here"/plugin/.claude-plugin/plugin.json >/dev/null
die() { echo "FAIL: $*" >&2; exit 1; }
unpinned() { grep -HnE '^\s*(- )?uses:' "$@" | grep -vE 'uses: \./|@[0-9a-f]{40}( |$)'; }

uvx copier copy --quiet --defaults --vcs-ref=HEAD -d project_name=demo "$here" "$out"
cd "$out"
git init -q -b main && git add -A && git -c commit.gpgsign=false commit -qm "feat: init"
commit() { git add -A && git -c commit.gpgsign=false commit -q --allow-empty -m "$1"; }
reset() { git reset -q --hard "$1" && git clean -fdq -e target; }
log=$(mktemp)
rejects() { # rejects WHY CMD...: CMD must fail on the bad example, saying WHY (output in $log)
  local why=$1; shift
  if "$@" >"$log" 2>&1 || ! grep -q "$why" "$log"; then
    cat "$log"; echo "FAIL: $* did not reject the bad example with '$why'" >&2; exit 1
  fi
  echo "ok: $* rejects the bad example: $(grep -m1 "$why" "$log" | cut -c1-90)"
}
fn_bad() { printf '%s\n' "$1" >> "$2"; }
init=$(git rev-parse HEAD)
dupe=$'pub fn total(xs: &[u64]) -> u64 {\n    let mut t = 0;\n    for x in xs {\n        t += x * 2 + 1;\n    }\n    if t > 100 {\n        t -= 7;\n    }\n    let mut u = 3;\n    for x in xs {\n        u = u * 31 + x;\n    }\n    t + u\n}'
new_crate() { # a crate that depends on config and never uses it
  mkdir -p crates/extra/src
  printf '[package]\nname = "extra"\nversion.workspace = true\nedition.workspace = true\nrust-version.workspace = true\npublish.workspace = true\n\n[dependencies]\nconfig.workspace = true\n\n[lints]\nworkspace = true\n' > crates/extra/Cargo.toml
  echo '//! Extra.' > crates/extra/src/lib.rs
  cargo generate-lockfile -q --offline
}

echo "== workflows: every action and the shared workflow pinned to a commit SHA"
unpinned "$here"/.github/workflows/*.yml .github/workflows/*.yml && die "unpinned action"
printf '    steps:\n      - uses: Swatinem/rust-cache@v2\n' > "$log.yml"
unpinned "$log.yml" >/dev/null || die "the pin check accepted a tag"
echo "ok: all pinned; the check rejects a tag"
min=$(sed -n 's/^_min_copier_version: "\(.*\)"/\1/p' "$here/copier.yml")
uvx "copier@$min" copy --quiet --defaults --vcs-ref=HEAD -d project_name=demo "$here" "$out.old"
unpinned "$out.old"/.github/workflows/ci.yml && die "copier $min does not pin the shared workflow"
mv "$out.old" "$out.min"
echo "ok: the declared minimum copier ($min) pins the shared workflow"
jq -e '.permissions.deny | index("Bash(LEFTHOOK=0 *)") and index("Bash(git -c core.hooksPath*)")' .claude/settings.json >/dev/null \
  || die "hook bypasses are not denied"

echo "== clean project passes every gate"
just check
just secrets
just msrv

echo "== 1 copy-paste detector"
mkdir -p crates/config/src/dupes tests && fn_bad "$dupe" crates/config/src/dupes/a.rs && fn_bad "$dupe" tests/b.rs
rejects "Clone found" just dup
commit "feat: existing copies"
git update-ref refs/remotes/origin/main HEAD
just dup
echo "ok: copies already on origin/main pass"
fn_bad "$dupe" crates/app/src/c.rs
rejects "Clone found" just dup
git update-ref -d refs/remotes/origin/main; reset "$init"

echo "== 2 unused code and unused dependencies"
fn_bad 'fn unused_helper() -> u8 { 1 }' crates/app/src/main.rs
rejects 'never used' just lint; reset "$init"
new_crate
rejects unused_dependency just unused; reset "$init"

echo "== 3 shared-module ban"
fn_bad $'/// Home.\n#[must_use]\npub fn home() -> Option<String> {\n    std::env::var("HOME").ok()\n}' crates/config/src/lib.rs
rejects 'disallowed method' just lint; reset "$init"

echo "== 5 crate boundaries (only app may depend on config)"
sed -i 's/^deny = \[/deny = [{ crate = "config", wrappers = ["app"], reason = "demo" },/' deny.toml
just deny
new_crate
rejects 'error\[banned\]' just deny; reset "$init"

echo "== 6 secret scanning on commit"
echo 'clean = 1' > clean.txt && git add clean.txt && lefthook run pre-commit --no-auto-install
printf 'token = "ghp_%s"\n' "$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 36)" > leak.txt
git add leak.txt
rejects "leaks found" lefthook run pre-commit --no-auto-install; reset "$init"

echo "== 8 commit messages"
commit "feat: add login" && scripts/commit-msg.sh --range "$init" HEAD
commit "Added login"
rejects "bad commit subject" scripts/commit-msg.sh --range "$init" HEAD
echo "feat: add login" > msg && scripts/commit-msg.sh msg
echo "Added login" > msg
rejects "bad commit subject" scripts/commit-msg.sh msg
echo "feat: add login with a subject that runs past fifty chars" > msg
rejects "bad commit subject" scripts/commit-msg.sh msg
reset "$init"
bump="build(deps): bump tracing-subscriber from 0.3.18 to 0.3.19"
git -c commit.gpgsign=false commit -q --allow-empty --author "dependabot[bot] <bot@example.com>" -m "$bump"
commit 'Revert "feat: add login with a long enough subject"'
scripts/commit-msg.sh --range "$init" HEAD
echo "ok: a Dependabot subject and a git revert subject pass in CI"
commit "$bump"
rejects "bad commit subject" scripts/commit-msg.sh --range "$init" HEAD; reset "$init"
commit 'Revert "anything at all"'
rejects "bad commit subject" scripts/commit-msg.sh --range "$init" HEAD; reset "$init"
commit "Merge whatever I want"
rejects "bad commit subject" scripts/commit-msg.sh --range "$init" HEAD; reset "$init"

echo "== 9 template-owned and project-owned files"
sed -i 's/^rust.unsafe_code = "forbid"/rust.unsafe_code = "allow"/' Cargo.toml
rejects "out of date" just lints-check; reset "$init"
new_crate && sed -i '/^\[lints\]/,$d' crates/extra/Cargo.toml
rejects "workspace = true" just lints-check; reset "$init"
printf '[profile.release]\nlto = true\n' >> Cargo.toml
rejects "above the line" just lints
grep -q '^lto = true' Cargo.toml || die "just lints deleted content after its block"
reset "$init"
sed -i 's/^\[workspace.dependencies\]/\n[profile.release]\nlto = true\n\n\n[workspace.dependencies]/' Cargo.toml
cp Cargo.toml Cargo.toml.want && just lints
cmp Cargo.toml Cargo.toml.want || die "just lints rewrote content above its block"
echo "ok: just lints keeps everything above its block, blank lines included"
reset "$init"
above() { awk -v t="$1" '/^\[workspace.dependencies\]/ { printf "%s\n\n", t } { print }' Cargo.toml > Cargo.new && mv Cargo.new Cargo.toml; }
above $'[workspace.lints.rust]\nmissing_docs = "warn"\n[workspace.lints.clippy] # ours\nprint_stdout = "deny"'
just lints && just lints-check
grep -qx 'clippy.print_stdout = "deny"' lints.toml || die "just lints dropped a lint under a commented header"
echo "ok: lints under a header with a comment move to lints.toml"
reset "$init"
above $'[workspace.lints.rust]\nunexpected_cfgs = { level = "warn", check-cfg = [\n  "cfg(x)",\n] }'
cp Cargo.toml Cargo.toml.want
rejects "cannot move" just lints
{ cmp Cargo.toml Cargo.toml.want && git diff --exit-code lints.toml; } || die "just lints wrote after refusing"
reset "$init"
above $'[workspace.lints.clippy]\n  print_stdout = "deny"'
rejects "cannot move" just lints; reset "$init"
echo 'rust.missing_docs = "deny"' >> lints.toml && just lints
echo '# mine' | tee -a clippy.toml deny.toml docs/shared-modules.md crates/app/Cargo.toml >/dev/null
echo 'local edit' >> AGENTS.md && commit "chore: local edits"
mine=$(git rev-parse HEAD)
uvx copier recopy --quiet --defaults --overwrite --vcs-ref=HEAD
git diff --exit-code "$mine" -- Cargo.toml lints.toml clippy.toml deny.toml docs crates
if grep -q 'local edit' AGENTS.md; then echo "FAIL: copier kept a local edit to AGENTS.md" >&2; exit 1; fi
echo "ok: copier recopy keeps project-owned files and resets template-owned ones"
reset "$init"

echo "== 9b copier update from the first release (ea66d1c), and adoption with an existing deny.toml"
old="$out.old" && mkdir "$old"
(
  cd "$old"
  uvx copier copy --quiet --defaults --vcs-ref=ea66d1c -d project_name=demo "$here" .
  cargo generate-lockfile -q --offline
  git init -q -b main && git add -A && git -c commit.gpgsign=false commit -qm "feat: init"
  uvx copier update --quiet --defaults --vcs-ref=HEAD
  grep -q '^\[licenses\]' deny.toml || die "test setup: the old deny.toml should keep its own tables"
  rejects "run 'just lints'" just lints-check
  just lints
  grep -q '^[a-z]' lints.toml && die "lints moved from the old Cargo.toml duplicate the template: $(cat lints.toml)"
  just check
  rejects "set rust-version" just msrv
)
echo "ok: an old project updates; its lints move, its deny.toml tables win, msrv says what is missing"

echo "== 12 Stop hook lints only changed crates, committed work included"
hook() { echo "{\"cwd\": \"$out/crates\"}" | .claude/hooks/lint-changed.sh; }
git update-ref refs/remotes/origin/main HEAD
hook
fn_bad 'pub fn unused_in_config() {}' crates/config/src/lib.rs && commit "feat: bad config"
git update-ref refs/remotes/origin/main HEAD
fn_bad 'fn unused_helper() -> u8 { 1 }' crates/app/src/main.rs && commit "feat: bad app"
rejects "never used" hook
grep -qx 'lint-changed: cargo clippy -p app' "$log" || { cat "$log"; echo "FAIL: hook did not lint only app" >&2; exit 1; }
reset HEAD~1
fn_bad '// a clean change to app' crates/app/src/main.rs && commit "feat: clean app"
hook
echo "ok: the hook passes when only clean crates changed (config, unchanged, is not linted)"
git update-ref -d refs/remotes/origin/main; reset "$init"

echo "== 13 debt mode"
just debt && git diff --exit-code lints.toml
fn_bad 'pub fn a() -> u8 { "1".parse().unwrap() }' crates/config/src/lib.rs
fn_bad 'pub fn b() -> u8 { "2".parse().unwrap() }' crates/config/src/lib.rs
rejects 'used .unwrap()' just lint
just debt
grep -qx 'clippy.unwrap_used = "allow" # 2' lints.toml || { cat lints.toml; echo "FAIL: debt count" >&2; exit 1; }
just lint
echo "ok: debt mode lists failing lints with counts and then passes"
reset "$init"

echo "== 14 minimum Rust version"
fn_bad 'pub fn lock(f: &std::fs::File) -> std::io::Result<()> { f.lock() }' crates/config/src/lib.rs
rejects file_lock just msrv; reset "$init"

echo "all gates proven"
