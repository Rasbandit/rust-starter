#!/usr/bin/env bash
# Renders the template into a temp dir and runs every gate there. Each gate is shown to accept
# the clean project and to reject a bad example. KEEP=1 keeps the temp dir.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d) stub=$(mktemp -d)
[[ -n ${KEEP:-} ]] || trap 'rm -rf "$stub" "$out" "$out.old" "$out.min" "$out.adopt" "$out.docker" "$out.docker.tpl" "$out.docker.adopt"' EXIT
shellcheck "$here"/check.sh "$here"/template/.config/scripts/*.sh "$here"/template/.claude/hooks/*.sh
actionlint "$here"/.github/workflows/*.yml
jq -e . "$here"/.claude-plugin/marketplace.json "$here"/plugin/.claude-plugin/plugin.json >/dev/null
die() { echo "FAIL: $*" >&2; exit 1; }
export CI=true # the renders below have no git hooks installed; 6a unsets it to test that check
pins="$here/template/.config/scripts/workflows-check.sh"
grep -q 'extend-identifiers' "$here/README.md" || die "README must point adopters at extend-identifiers, not extend-words, for a typos baseline"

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
says() { # says WANT CMD...: CMD must pass and print a line matching WANT (output in $log)
  local want=$1; shift
  "$@" >"$log" 2>&1 && grep -q -- "$want" "$log"
}
init=$(git rev-parse HEAD)
dupe=$'pub fn total(xs: &[u64]) -> u64 {\n    let mut t = 0;\n    for x in xs {\n        t += x * 2 + 1;\n    }\n    if t > 100 {\n        t -= 7;\n    }\n    let mut u = 3;\n    for x in xs {\n        u = u * 31 + x;\n    }\n    t + u\n}'
new_crate() { # a crate that depends on config and never uses it
  mkdir -p crates/extra/src
  printf '[package]\nname = "extra"\nversion.workspace = true\nedition.workspace = true\nrust-version.workspace = true\npublish.workspace = true\n\n[dependencies]\nconfig.workspace = true\n\n[lints]\nworkspace = true\n' > crates/extra/Cargo.toml
  echo '//! Extra.' > crates/extra/src/lib.rs
  cargo generate-lockfile -q --offline
}

echo "== workflows: every action and the shared workflow pinned to a commit SHA"
for d in "$here" "$out"; do "$pins" "$d" || die "unpinned action or invalid workflow in $d"; done
wf="$stub/wf" && mkdir -p "$wf/.github/workflows" "$wf/.github/actions/a"
workflow() { printf 'on: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n%s\n' "$1" > "$wf/.github/workflows/a.yml"; }
sha40=3d3c42e5aac5ba805825da76410c181273ba90b1
printf 'runs:\n  using: composite\n  steps:\n    - uses: "actions/cache@%s"\n' $sha40 > "$wf/.github/actions/a/action.yml"
workflow "      - uses: actions/checkout@$sha40 # v7"$'\n      - uses: ./.github/actions/a'
printf 'name: a\ndescription: a\n' >> "$wf/.github/actions/a/action.yml"
"$pins" "$wf" || die "the workflow check refused pinned and local actions"
for bad in actions/checkout@v7 "'actions/checkout@main'" docker://alpine:3 actions/checkout; do
  workflow "      - uses: $bad"
  rejects "pin these to a commit SHA" "$pins" "$wf"
done
workflow $'      - run: echo ${{ nope.x }}'
rejects 'undefined variable "nope"' "$pins" "$wf"
workflow '      - run: echo'; sed -i 's/@[0-9a-f]*/@v4/' "$wf/.github/actions/a/action.yml"
rejects "actions/a/action.yml" "$pins" "$wf"
echo "ok: all pinned; the check rejects a tag"

echo "== workflows: the private git step keeps the key in ssh-agent, fails closed and rewrites one URL"
ci="$here/.github/workflows/rust-ci.yml"
[[ $(grep -c 'secrets.private_git_key' "$ci") == 1 ]] || die "the private git step must be written once (a YAML anchor), not copied per job"
step=$(yq 'explode(.) | .jobs.check.steps[] | select(.env.KEY) | .run' "$ci")
for job in check test msrv; do
  [[ $(yq "explode(.) | .jobs.$job.steps[] | select(.env.KEY) | .run" "$ci") == "$step" ]] || die "$job lacks the private git step"
done
pg=$(mktemp -d) pgkey=$(mktemp -d)
ssh-keygen -q -t ed25519 -N '' -C '' -f "$pgkey/id"
private_git() { : > "$pg/env"; env -i PATH="$PATH" RUNNER_TEMP="$pg" GITHUB_ENV="$pg/env" KEY="$1" URL="$2" bash --noprofile --norc -eo pipefail -c "$step"; }
rejects "private_git_key is not available" private_git "" https://github.com/Org/dep
rejects "private_git_url must be" private_git "$(cat "$pgkey/id")" git@github.com:Org/dep
private_git "$(cat "$pgkey/id")" https://github.com/Org/dep >"$log" 2>&1 || { cat "$log"; die "the private git step failed on a valid key"; }
{ grep -qxF 'GIT_CONFIG_KEY_0=url.ssh://git@github.com/Org/dep.insteadOf' "$pg/env" && grep -qxF 'GIT_CONFIG_VALUE_0=https://github.com/Org/dep' "$pg/env"; } \
  || die "the private git step did not rewrite exactly the given URL: $(cat "$pg/env")"
pgenv() { sed -n "s/^$1=//p" "$pg/env"; }
(grep -q ED25519 < <(SSH_AUTH_SOCK=$(pgenv SSH_AUTH_SOCK) ssh-add -l) && kill "$(pgenv SSH_AGENT_PID)") || die "the key is not in the agent, or the agent pid is not exported"
grep -rqF "$(sed -n 2p "$pgkey/id")" "$log" "$pg" && die "the key reached the step's output or a file"
rm -rf "$pg" "$pgkey"
echo "ok: the private git step fails without a key or with a non-GitHub URL, rewrites one URL, keeps the key in the agent"
echo "== workflows: a public repo's Rust cache holds crates.io crates only, saved from main after the stripper"
# rust-cache saves ~/.cargo/git (a private dependency's clone) with no hook to strip it first.
grep -q 'Swatinem/rust-cache' "$ci" && die "rust-ci.yml uses rust-cache, which saves ~/.cargo/git"
saves=0
for job in $(yq '.jobs | keys | .[]' "$ci"); do
  for i in $(yq "explode(.) | .jobs.$job.steps | to_entries | map(select(.value.uses // \"\" | test(\"cache/save\"))) | .[].key" "$ci"); do
    saves=$((saves + 1))
    prev=$(yq "explode(.) | .jobs.$job.steps[$((i - 1))]" "$ci")
    grep -q 'run: .config/scripts/cache-strip-private.sh target' <<<"$prev" || die "$job saves its cache without the stripper just before"
    [[ $(yq '.if' <<<"$prev") == $(yq "explode(.) | .jobs.$job.steps[$i].if" "$ci") ]] || die "$job: the stripper and the save run under different conditions"
    grep -qF "github.ref == 'refs/heads/main'" <<<"$(yq "explode(.) | .jobs.$job.steps[$i].if" "$ci")" || die "$job saves its cache outside main"
  done
done
[[ $saves == 3 ]] || die "check, test and msrv should each save a cache, found $saves saves"
[[ $(yq 'explode(.) | .jobs[].steps[] | select(.run // "" | test("cache-strip-private")) | .env.KEEP_GIT_CRATES' "$ci" | sort -u) == "\${{ github.event.repository.private }}" ]] \
  || die "only a private repo may keep git dependencies in its cache"
# rust-toolchain.toml can say stable: without the rustc version a new release hits the old key, rebuilds
# everything and never saves. Cargo.toml holds rust-version, msrv's toolchain.
for job in check test msrv; do
  key=$(yq "explode(.) | .jobs.$job.steps[] | select(.uses // \"\" | test(\"cache/restore\")) | .with.key" "$ci")
  [[ $key == *steps.rustc.outputs.version* && $key == *Cargo.toml* && $key == *Cargo.lock* ]] || die "$job's cache key lacks the rustc version, Cargo.toml or Cargo.lock: $key"
  # Nothing an older compiler built is reused, yet the stripper keeps it (it goes by crate name), so a
  # cache restored across a Rust release would carry one more dead copy of every crate each time.
  while read -r k; do [[ $k == *steps.rustc.outputs.version* ]] || die "$job restores another compiler's cache, which only grows: $k"; done \
    < <(yq "explode(.) | .jobs.$job.steps[] | select(.uses // \"\" | test(\"cache/restore\")) | .with[\"restore-keys\"]" "$ci" | grep .)
  # A repo made public must not restore the caches it saved while private.
  while read -r k; do [[ $k == *repository.private* ]] || die "$job's cache key does not name the repo's visibility: $k"; done \
    < <(echo "$key"; yq "explode(.) | .jobs.$job.steps[] | select(.uses // \"\" | test(\"cache/restore\")) | .with[\"restore-keys\"]" "$ci" | grep .)
  [[ $(yq "explode(.) | .jobs.$job.steps[] | select(.uses // \"\" | test(\"cache/restore\")) | .if" "$ci") == *"runner.environment != 'self-hosted'"* ]] \
    || die "$job restores GitHub's cache on your own machine, which keeps its own"
done
grep -qE 'pull_request|github.ref' <<<"$(yq '.jobs.test.if' "$ci")" && die "the test job must also run on main, or main is untested and its cache never saved"
echo "== workflows: no job waits for another; each decides in its first step what the change can break"
grep -qE '^    needs:' "$ci" && die "a job in rust-ci.yml waits for another job"
scope=$(yq 'explode(.) | .jobs.check.steps[] | select(.id == "scope") | .run' "$ci")
docs=$(yq '.on.workflow_call.inputs.docs-only.default' "$ci")
for job in check test msrv; do
  [[ $(yq "explode(.) | .jobs.$job.steps[1].id" "$ci") == scope ]] || die "$job does not decide its scope right after the checkout"
  # Every later step that costs time follows it: nothing builds, restores or fetches on a docs-only change.
  loose=$(yq "explode(.) | .jobs.$job.steps[] | select((.if // \"\" | test(\"steps.(scope|cache|tools).out|inputs.self-test\") | not) and .id != \"scope\" and .id != \"tools\") | .run // .uses" "$ci" | grep -vE '^actions/checkout@|wiring-check.sh$' || true)
  [[ -z $loose ]] || die "$job runs on a docs-only pull request: $loose"
done
sr=$(mktemp -d)
scoped() { # scoped WANT DOCS COMMAND: WANT is the scope's rust= after COMMAND changes a repo
  local got base
  rm -rf "$sr/r" && git init -q -b main "$sr/r"
  got=$(cd "$sr/r" && mkdir -p crates web docs && echo 'fn main() {}' > crates/a.rs && echo '# A' > README.md && echo 1 > web/a.ts && commit "feat: a" \
    && base=$(git rev-parse HEAD) && eval "$3" && commit "feat: b" \
    && env GITHUB_OUTPUT="$sr/out" BASE="${4-$base}" DOCS="$2" bash --noprofile --norc -eo pipefail -c "$scope" 2>/dev/null)
  [[ $got == "rust=$1" ]] || die "scope said '$got', want rust=$1, after: $3"
}
scoped false "$docs" 'echo b >> README.md'
scoped true "$docs" 'echo b >> README.md; echo "// b" >> crates/a.rs'
scoped true "$docs" 'echo 2 > web/a.ts'
scoped false '(\.md|^web/.*)$' 'echo 2 > web/a.ts; echo b >> README.md'
scoped true "$docs" 'git mv crates/a.rs docs/a.rs' # code moved to docs/ is a code change
scoped true "$docs" ':' # nothing changed: build
scoped true "$docs" 'echo b >> README.md' 0123456789012345678901234567890123456789 # the diff fails: build
scoped true "$docs" 'echo b >> README.md' '' # a push
scoped true '(\.md|^web/' 'echo b >> crates/a.rs' # not a valid regex: build, not skip everything
# A regex that matches an empty line matches every path: an unset one, a YAML | block, an optional group.
for d in '' $'(\\.md|^web/.*)$\n' $'\n^docs/' '(\.md)?' '^web/|'; do scoped true "$d" 'echo b >> crates/a.rs'; done
scoped true '--help' 'echo b >> crates/a.rs' # a pattern, never an option of grep
rm -rf "$sr"
srt=$(yq 'explode(.) | .jobs.check.steps[] | select(.run // "" | test("sr-target")) | .run' "$ci")
for job in check test msrv; do
  steps=$(yq "explode(.) | .jobs.$job.steps[] | (.id // \"\") + \" \" + (.if // \"\" | trim) + \" \" + (.run // .uses // \"\" | split(\"\n\") | .[0])" "$ci")
  # Only there, and before anything builds: sr-target refuses a target/ that exists.
  grep -q "runner.environment == 'self-hosted' if command -v sr-target" <<<"$steps" || die "$job does not run sr-target on your own machine only"
  [[ $(grep -nE 'command -v sr-target|^rustc ' <<<"$steps" | cut -d: -f2 | cut -c1-6 | paste -sd'|' -) == *"|rustc " ]] || die "$job runs sr-target after the toolchain step: $steps"
done
srb=$(mktemp -d) && printf '#!/bin/sh\necho linked\n' > "$srb/sr-target" && chmod +x "$srb/sr-target"
[[ $(PATH="$srb:$PATH" bash -eo pipefail -c "$srt") == linked && $(bash -eo pipefail -c "$srt") == "::warning::"* ]] || die "the sr-target step must run the machine's command, and only warn without it"
rm -r "$srb"
missing=$(yq 'explode(.) | .jobs.test.steps[] | select(.id == "tools") | .run' "$ci")
[[ $(GITHUB_OUTPUT=/dev/null TOOLS="bash no-such-tool sed nor-this" bash -eo pipefail -c "$missing") == "missing=no-such-tool,nor-this" \
  && $(GITHUB_OUTPUT=/dev/null TOOLS="bash sed" bash -eo pipefail -c "$missing") == "missing=" ]] || die "the tools step does not list exactly the tools the runner lacks"
echo "ok: no job waits; docs-only (and web-only, when asked) builds nothing; an unclear diff builds; only missing tools are installed"
[[ $(yq '.env.CARGO_INCREMENTAL' "$ci") == 0 && $(yq '.env.CARGO_PROFILE_DEV_DEBUG' "$ci") == line-tables-only ]] \
  || die "rust-ci.yml must build without incremental state and with line tables only"
strip_fixture() { # a target dir with crates.io crates (serde; md-5, whose library is md5), git ones
  # (room-core; rc-proto, whose library is rcp), a workspace one (app) and one from another registry (corp-secret)
  rm -rf "$1" && mkdir -p "$1" && cd "$1"
  local io='source = "registry+https://github.com/rust-lang/crates.io-index"' git='source = "git+https://github.com/Org/private?rev=a#a"'
  printf '[[package]]\nname = "%s"\nversion = "0.1.0"\n%s\n\n' room-core "$git" rc-proto "$git" serde "$io" md-5 "$io" \
    c "$git" libc "$io" log "$io" cfg-if "$io" corp-cfg-if 'source = "registry+https://crates.corp.example/index"' corp-secret 'source = "registry+https://crates.corp.example/index"' > Cargo.lock
  printf '[[package]]\nname = "app"\nversion = "0.1.0"\n\n[[package]]\nname = "log"\nversion = "0.1.0"\n' >> Cargo.lock
  local p h=0123456789abcdef i=aaaaaaaaaaaaaaaa j=bbbbbbbbbbbbbbbb io_src=/h/.cargo/registry/src/index.crates.io-1 git_src=/h/.cargo/git/checkouts/private-1/a corp_src=/h/.cargo/registry/src/crates.corp.example-2
  dep_info() { echo "$PWD/$1: $2" > "$1"; } # FILE SOURCE: what rustc writes beside a crate; the first source is the crate's root
  for p in target/debug target/llvm-cov-target/debug target/wasm32v1-none/release; do
    mkdir -p "$p/deps" "$p/build/room-core-$h/out" "$p/.fingerprint/serde-$h" "$p/.fingerprint/room-core-$h" "$p/incremental/x" "$p/build/serde/$h/out" "$p/build/room-core/$h/out" \
      "$p/.fingerprint/md-5-$h" "$p/.fingerprint/rc-proto-$h" "$p/.fingerprint/corp-secret-$h"
    touch "$p/build/serde/$h/out/libserde-$h.rlib" "$p/build/room-core/$h/out/libroom_core-$h.rlib"
    touch "$p/deps/libserde-$h.rlib" "$p/deps/serde-$h.d" "$p/deps/libroom_core-$h.rlib" "$p/deps/room_core-$h.d" "$p/deps/libapp-$h.rlib" "$p/deps/app-$h" "$p/app" "$p/app.d"
    touch "$p/.fingerprint/md-5-$h/lib-md5" "$p/.fingerprint/md-5-$h/lib-md5.json" "$p/deps/libmd5-$h.rlib" "$p/deps/md5-$h.d" \
      "$p/.fingerprint/rc-proto-$h/lib-rcp" "$p/deps/librcp-$h.rlib" "$p/deps/librcp-$h.rmeta" "$p/deps/rcp-$h.d" \
      "$p/deps/libcorp_secret-$h.rlib" "$p/deps/corp_secret-$h.d"
    touch "$p/.fingerprint/serde-$h/lib-serde" "$p/.fingerprint/room-core-$h/run-build-script-build-script-build"
    dep_info "$p/deps/serde-$h.d" $io_src/serde-0.1.0/src/lib.rs
    dep_info "$p/build/serde/$h/out/serde-$h.d" $io_src/serde-0.1.0/src/lib.rs
    dep_info "$p/deps/md5-$h.d" $io_src/md-5-0.1.0/src/lib.rs
    # A private crate can set `[lib] name = "cfg_if"`, the name of crates.io's cfg-if.
    mkdir -p "$p/.fingerprint/corp-cfg-if-$h" "$p/.fingerprint/cfg-if-$i"
    touch "$p/.fingerprint/corp-cfg-if-$h/lib-cfg_if" "$p/.fingerprint/cfg-if-$i/lib-cfg_if" "$p"/deps/libcfg_if-{$h,$i,$j}.{rlib,rmeta}
    dep_info "$p/deps/cfg_if-$h.d" $corp_src/corp-cfg-if-0.1.0/src/lib.rs
    dep_info "$p/deps/cfg_if-$i.d" $io_src/cfg-if-0.1.0/src/lib.rs
    # serde's build script: the program (it has dep-info), and its run, which only its package names.
    mkdir -p "$p/build/serde-$i" "$p/.fingerprint/serde-$i" "$p/build/serde-$j/out" "$p/.fingerprint/serde-$j"
    touch "$p/.fingerprint/serde-$i/build-script-build-script-build" "$p/.fingerprint/serde-$j/run-build-script-build-script-build" "$p/build/serde-$j/out/gen.rs"
    dep_info "$p/build/serde-$i/build_script_build-$i.d" $io_src/serde-0.1.0/build.rs
  done
  # The newer build-dir layout: no .fingerprint/, each package in build/<pkg>/<hash>/; a build
  # script's output names no checkout, so only the stripper can remove it.
  p=target/new/debug
  mkdir -p "$p/build/serde/$h/out" "$p/build/serde/$h/fingerprint" "$p/build/room-core/$h/out" "$p/deps" target/nextest/ci target/tmp \
    target/doc/app/build/serde target/..hidden target/wasm32v1-none/doc/priv/build/serde/x/fingerprint
  touch "$p/build/serde/$h/out/libserde-$h.rlib" "$p/deps/libserde-$h.rlib" "$p/deps/libroom_core-$h.rlib" target/nextest/ci/junit.xml target/tmp/x \
    target/doc/app/build/serde/index.html target/..hidden/x
  # As cargo 1.100 lays it out: a crate, its build script and the script's run, each in its own hash.
  mkdir -p "$p"/build/{cfg-if,corp-cfg-if,serde}/{$h,$i,$j}/{out,fingerprint}
  dep_info "$p/deps/serde-$h.d" $io_src/serde-0.1.0/src/lib.rs
  dep_info "$p/build/serde/$h/out/serde-$h.d" $io_src/serde-0.1.0/src/lib.rs
  dep_info "$p/build/serde/$i/out/build_script_build.d" $io_src/serde-0.1.0/build.rs
  touch "$p/build/serde/$j/fingerprint/run-build-script-build-script-build"
  dep_info "$p/build/serde/$j/out/zstd.d" zstd/lib/common.h # C code its script built
  dep_info "$p/build/cfg-if/$i/out/cfg_if-$i.d" $io_src/cfg-if-0.1.0/src/lib.rs
  dep_info "$p/build/cfg-if/$h/out/cfg_if-$h.d" $corp_src/cfg-if-0.1.0/src/lib.rs # its lockfile entry moved here from a private registry
  dep_info "$p/build/corp-cfg-if/$h/out/cfg_if-$h.d" $corp_src/corp-cfg-if-0.1.0/src/lib.rs
  touch "$p"/build/cfg-if/{$h,$i,$j}/out/libcfg_if.rmeta
  # Git crate `c` writes libc-<hash>.rlib, the name of crates.io libc's library.
  touch target/debug/deps/libc-fedcba9876543210.rlib "target/debug/deps/liblibc-$h.rlib"
  dep_info "target/debug/deps/libc-$h.d" $io_src/libc-0.1.0/src/lib.rs
  dep_info target/debug/deps/c-fedcba9876543210.d $git_src/src/lib.rs
  # A workspace crate `log` beside crates.io's: only the dep-info tells which hash is whose.
  local l=1111111111111111 w=2222222222222222 g=3333333333333333
  p=target/debug
  mkdir -p "$p/.fingerprint/log-$l" "$p/.fingerprint/log-$w"
  touch "$p"/.fingerprint/log-{$l,$w}/lib-log
  touch "$p"/deps/liblog-{$l,$w,$g}.rlib
  echo "$PWD/$p/deps/log-$l.d: /h/.cargo/registry/src/index.crates.io-1/log-0.1.0/src/lib.rs" > "$p/deps/log-$l.d"
  echo "$PWD/$p/deps/log-$w.d: crates/log/src/lib.rs /h/.cargo/registry/src/index.crates.io-1/x.rs" > "$p/deps/log-$w.d"
  p=target/new/debug
  mkdir -p "$p"/build/log/{$l,$w,$g}/out
  echo "$PWD/$p/build/log/$l/out/log-$l.d: /h/.cargo/registry/src/index.crates.io-1/log-0.1.0/src/lib.rs" > "$p/build/log/$l/out/log-$l.d"
  echo "$PWD/$p/build/log/$w/out/log-$w.d: crates/log/src/lib.rs" > "$p/build/log/$w/out/log-$w.d"
  echo "private generated code" > "$p/build/room-core/$h/out/gen.rs"
  touch target/lcov.info target/CACHEDIR.TAG target/llvm-cov-target/a.profraw target/llvm-cov-target/demo.profdata
  mkdir -p target/doc/app cargo/git/checkouts/private-1 cargo/git/db/private-1
  mkdir -p cargo/registry/{index,cache,src}/{index.crates.io-1,crates.corp.example-2,index.crates.io-mirror.example-3}
}
strip=$out/.config/scripts/cache-strip-private.sh sf=$(mktemp -d)
(
  strip_fixture "$sf/w"
  CARGO_HOME=$PWD/cargo "$strip" target >"$log" 2>&1 || { cat "$log"; die "the stripper failed on a clean tree"; }
  h=0123456789abcdef i=aaaaaaaaaaaaaaaa j=bbbbbbbbbbbbbbbb
  for p in target/debug target/llvm-cov-target/debug target/wasm32v1-none/release; do
    [[ -f $p/deps/libserde-$h.rlib && -f $p/deps/serde-$h.d && -d $p/.fingerprint/serde-$h && -f $p/build/serde/$h/out/libserde-$h.rlib ]] || die "the stripper dropped a crates.io crate in $p"
    [[ -f $p/deps/libmd5-$h.rlib && -f $p/deps/md5-$h.d && -f $p/.fingerprint/md-5-$h/lib-md5 ]] || die "the stripper dropped a crates.io crate whose library is renamed in $p"
    # rc-proto's files name no checkout here (as with trim-paths), so only the stripper can remove them.
    for f in "deps/libroom_core-$h.rlib" "deps/room_core-$h.d" "build/room-core-$h" ".fingerprint/room-core-$h" build/room-core "deps/libapp-$h.rlib" "deps/app-$h" app app.d incremental \
      "deps/librcp-$h.rlib" "deps/librcp-$h.rmeta" "deps/rcp-$h.d" ".fingerprint/rc-proto-$h" "deps/libcorp_secret-$h.rlib" "deps/corp_secret-$h.d" ".fingerprint/corp-secret-$h"; do
      [[ ! -e $p/$f ]] || die "the stripper left $p/$f"
    done
  done
  [[ $(cd cargo/registry && echo */*) == "cache/index.crates.io-1 index/index.crates.io-1 src/index.crates.io-1" ]] \
    || die "the stripper keeps another registry's crates in CARGO_HOME/registry, or drops crates.io's"
  [[ ! -e target/lcov.info && ! -e target/llvm-cov-target/a.profraw && ! -e target/llvm-cov-target/demo.profdata && ! -e target/doc && ! -e cargo/git && -f target/CACHEDIR.TAG ]] \
    || die "the stripper left reports, docs or CARGO_HOME/git"
  [[ -f target/new/debug/build/serde/$h/out/libserde-$h.rlib && -f target/new/debug/deps/libserde-$h.rlib ]] || die "the stripper dropped a crates.io crate in the newer layout"
  [[ ! -e target/new/debug/build/room-core && ! -e target/new/debug/deps/libroom_core-$h.rlib ]] || die "the stripper left a git crate in the newer layout"
  for p in target/debug target/llvm-cov-target/debug target/wasm32v1-none/release; do
    [[ $(cd $p && echo deps/*cfg_if* .fingerprint/*cfg-if*) == "deps/cfg_if-$i.d deps/libcfg_if-$i.rlib deps/libcfg_if-$i.rmeta .fingerprint/cfg-if-$i" ]] \
      || die "a crate from another registry that builds cfg_if, or one without dep-info, must go and crates.io's cfg-if stay: $(ls $p/deps $p/.fingerprint)"
    [[ -f $p/build/serde-$i/build_script_build-$i.d && -d $p/.fingerprint/serde-$i && -f $p/build/serde-$j/out/gen.rs && -d $p/.fingerprint/serde-$j ]] \
      || die "the stripper dropped a crates.io build script or its run, so cargo would rebuild what needs it"
  done
  [[ $(cd target/new/debug/build && echo *cfg-if*/* serde/*) == "cfg-if/$i serde/$h serde/$i serde/$j" ]] || die "the newer layout keeps units by dep-info, not by name: $(cd target/new/debug/build && echo */*)"
  [[ ! -e target/nextest && ! -e target/tmp && ! -e target/doc && ! -e target/..hidden && ! -e target/wasm32v1-none/doc ]] || die "the stripper left a directory that is not a profile"
  [[ ! -e target/debug/deps/libc-fedcba9876543210.rlib && -f target/debug/deps/liblibc-$h.rlib ]] || die "the stripper kept a git crate named like a crates.io library"
  [[ -f target/debug/deps/liblog-1111111111111111.rlib && -d target/debug/.fingerprint/log-1111111111111111 ]] || die "the stripper dropped crates.io's log because a workspace crate has its name"
  [[ ! -e target/debug/deps/liblog-2222222222222222.rlib && ! -e target/debug/.fingerprint/log-2222222222222222 && ! -e target/debug/deps/liblog-3333333333333333.rlib ]] \
    || die "the stripper kept a workspace crate named like a crates.io one"
  [[ $(ls target/new/debug/build/log) == 1111111111111111 ]] || die "in the newer layout the stripper must keep crates.io's log and drop the workspace's: $(ls target/new/debug/build/log 2>&1)"
  # A private repo keeps its git dependencies, checkouts included, and still drops its own crates.
  strip_fixture "$sf/w"
  for f in room_core rcp; do echo "x: /h/.cargo/git/checkouts/private-1/a/src/lib.rs" > "target/debug/deps/$f-$h.d"; done
  KEEP_GIT_CRATES=true CARGO_HOME=$PWD/cargo "$strip" target >"$log" 2>&1 || { cat "$log"; die "the stripper failed with KEEP_GIT_CRATES"; }
  for f in "deps/libroom_core-$h.rlib" "deps/librcp-$h.rlib" "build/room-core-$h" ".fingerprint/rc-proto-$h" "deps/libserde-$h.rlib"; do
    [[ -e target/debug/$f ]] || die "KEEP_GIT_CRATES dropped $f"
  done
  [[ -d cargo/git/checkouts/private-1 && ! -e target/debug/deps/libapp-$h.rlib && ! -e target/debug/deps/libcorp_secret-$h.rlib && ! -e target/debug/app && ! -e target/lcov.info ]] \
    || die "KEEP_GIT_CRATES dropped the checkouts, or kept a workspace crate, another registry's or an output"
  strip_fixture "$sf/w"
  CARGO_HOME=$PWD/cargo "$strip" target/ >"$log" 2>&1 && [[ -f target/debug/deps/libserde-$h.rlib ]] || { cat "$log"; die "the stripper given target/ (trailing slash) dropped crates.io crates"; }
  strip_fixture "$sf/w"
  echo "/home/runner/.cargo/git/checkouts/private-1/a/src/lib.rs" >> target/debug/deps/serde-0123456789abcdef.d
  CARGO_HOME=$PWD/cargo rejects "still name a git checkout" "$strip" target
  for f in crates.corp.example-2 internal.example-0123456789abcdef index.crates.io-mirror.example-3; do
    strip_fixture "$sf/w"
    printf 'a\0/home/runner/.cargo/registry/src/%s/corp-secret-0.1.0/src/lib.rs\0b' $f > target/debug/deps/libserde-0123456789abcdef.rlib
    CARGO_HOME=$PWD/cargo rejects "another registry" "$strip" target
  done
  # Many leaks: a grep piped into head can die of SIGPIPE and look clean.
  strip_fixture "$sf/w"
  for i in $(seq 1 400); do printf 'x: /h/.cargo/registry/src/index.crates.io-1/serde-0.1.0/src/lib.rs\n/home/runner/.cargo/git/checkouts/private-1/a/src/%s.rs\n' "$i" > "target/debug/deps/serde-$(printf '%016x' "$i").d"; done
  CARGO_HOME=$PWD/cargo rejects "still name a git checkout" "$strip" target
  # An unreadable file: grep exits 2, which must not pass as clean.
  strip_fixture "$sf/w"
  touch target/debug/deps/libserde-0123456789abcdef.rmeta && chmod 000 target/debug/deps/libserde-0123456789abcdef.rmeta
  CARGO_HOME=$PWD/cargo rejects "could not be read" "$strip" target
  chmod 644 target/debug/deps/libserde-0123456789abcdef.rmeta
  # Run by hand on a laptop it would delete the developer's ~/.cargo/git (private checkouts that
  # need network and keys to fetch again), so outside CI it wants CARGO_HOME named.
  strip_fixture "$sf/w"
  mkdir -p home/.cargo/git/checkouts/private-1
  (unset CI CARGO_HOME && export HOME=$PWD/home && rejects "outside CI" "$strip" target) || exit 1
  [[ -d home/.cargo/git/checkouts/private-1 ]] || die "the stripper run outside CI deleted ~/.cargo/git"
  # Every build gate skipped: no target/, so nothing to leak; the save must still go ahead.
  strip_fixture "$sf/w"
  rm -rf target
  CARGO_HOME=$PWD/cargo "$strip" target >"$log" 2>&1 && [[ ! -e cargo/git ]] || { cat "$log"; die "the stripper failed without a target directory, or left CARGO_HOME/git"; }
  rm -rf target && echo "/home/runner/.cargo/git/checkouts/private-1/a/src/lib.rs" > target
  CARGO_HOME=$PWD/cargo rejects "is not a directory" "$strip" target
  strip_fixture "$sf/w"
  rm Cargo.lock
  CARGO_HOME=$PWD/cargo rejects "Cargo.lock not found" "$strip" target
)
rm -rf "$sf"
echo "ok: rust-ci.yml saves from main only, after the stripper; the stripper keeps crates.io crates and drops git and workspace ones"

echo "== workflows: one runner setting per class (heavy, light), never our own runners for forks"
[[ $(grep -cF 'runs-on: &heavy' "$ci") == 1 && $(grep -cF 'runs-on: &light' "$ci") == 1 && $(grep -cE 'runs-on: [^*]' "$ci") == 2 ]] \
  || die "rust-ci.yml must write each runner expression once (YAML anchors &heavy and &light), not per job"
nightly="$here/.github/workflows/rust-nightly.yml" advisories="$here/.github/workflows/rust-advisories.yml"
# One expression for every reusable job, but for the class. A job with another one is a bug: it would
# ignore the project's runners, or run on paid machines because nobody set them.
for f in "$ci" "$nightly" "$advisories"; do
  for job in $(yq '.jobs | keys | .[]' "$f"); do
    case $job in check | test | msrv | docker | fuzz | mutants) class=heavy ;; *) class=light ;; esac
    got=$(yq "explode(.) | .jobs.$job.runs-on" "$f") where="$(basename "$f") job $job"
    # Not head.repo.fork: head.repo is null once the fork is deleted, and null would pick our runners.
    [[ $got == *" || github.event.pull_request && github.event.pull_request.head.repo.full_name != github.repository && 'ubuntu-latest' || fromJSON(inputs.runs-on-$class || '\"ubuntu-latest\"') }}" ]] \
      || die "$where does not take its runner from inputs.runs-on-$class with the fork guard"
    [[ $got == "\${{ (github.event.repository.private || !github.event.repository) && inputs.runs-on-$class == '' && format(format('RUNNER_${class^^} is not set."*" {0}', '{9}'), '') || "* ]] \
      || die "$where does not stop a private repo that has no RUNNER_${class^^}"
  done
done
for v in IMAGE_TAG COMPOSE_PROJECT_NAME; do
  [[ $(yq ".jobs.docker.env.$v" "$ci") == *github.run_id*github.run_attempt* ]] || die "the docker job's $v is shared with other runs on the same machine"
done
[[ $(yq '.jobs.docker.steps[] | select(.with.load) | .with | .builder + .cache-from + .cache-to' "$ci") == *steps.buildx.outputs.name*"environment != 'self-hosted'"*"environment != 'self-hosted'"* ]] \
  || die "the docker job uses a shared builder, or GitHub's cache on your own machine"
echo "ok: heavy and light jobs take their runner from their input, forks from GitHub; a private repo with no runner set stops before a machine starts"
for f in "$nightly" "$advisories"; do
  while read -r run; do
    [[ $(yq "explode(.) | .jobs.$run.steps[] | select(.env.KEY) | .run" "$f") == "$step" ]] || die "$(basename "$f") job $run lacks rust-ci.yml's private git step"
    [[ $(yq "explode(.) | .jobs.$run.steps[] | select(.id == \"tools\") | .run" "$f") == "$missing" ]] || die "$(basename "$f") job $run lacks rust-ci.yml's tools step"
  done < <(yq '.jobs | keys | .[]' "$f")
done
echo "ok: the scheduled jobs prepare the runner as rust-ci.yml does"
# Public and network-neutral: a project's CI profile (runners, mirrors, caches) lives in the
# project and reaches these workflows only as inputs. No LAN address or LAN_* variable here.
lan=$(git -C "$here" ls-files -z | grep -zv -e '\.md$' -e '^check\.sh$' | (cd "$here" && xargs -0 grep -nIE '10\.0\.20\.[0-9]|(^|[^A-Za-z0-9_])LAN_[A-Z]' --)) \
  && die "LAN addresses or LAN_* variables in the starter: $lan"
echo "ok: no LAN address or LAN_* variable in the starter"
min=$(sed -n 's/^_min_copier_version: "\(.*\)"/\1/p' "$here/copier.yml")
uvx "copier@$min" copy --quiet --defaults --vcs-ref=HEAD -d project_name=demo "$here" "$out.old"
"$pins" "$out.old" || die "copier $min does not pin the shared workflow"
mv "$out.old" "$out.min"
echo "ok: the declared minimum copier ($min) pins the shared workflow"
jq -e '.permissions.deny | index("Bash(LEFTHOOK=0 *)") and index("Bash(git -c core.hooksPath*)") and index("Read(./.env.local)")' .claude/settings.json >/dev/null \
  || die "hook bypasses or .env.local reads are not denied"
jq -e '.enabledPlugins["rust-kit@rust-starter"]' .claude/settings.json >/dev/null || die "a new project should enable the plugin"
grep -qF "group: \${{ github.workflow }}-\${{ github.ref }}" .github/workflows/rust-starter.yml \
  || die "the concurrency group must carry the workflow name, apart from the project's own workflows"
[[ $(jq -c '.hooks.SubagentStop' .claude/settings.json) == "$(jq -c '.hooks.Stop' .claude/settings.json)" && $(jq -r '.hooks.SubagentStop[0].hooks[0].command' .claude/settings.json) == *lint-changed.sh ]] \
  || die "the lint hook must run when a subagent stops too: subagents make most edits"
echo "ok: settings deny bypasses and .env.local reads; the CI concurrency group is per workflow"
actionlint .github/workflows/rust-starter*.yml
grep -qF "skip-gates: \${{ vars.RUST_STARTER_SKIP_GATES }}" .github/workflows/rust-starter.yml \
  || die "the project workflow does not pass skip-gates from its repository variable"
{ grep -qF "runs-on-heavy: \${{ vars.RUNNER_HEAVY }}" .github/workflows/rust-starter.yml \
  && grep -qF "runs-on-light: \${{ vars.RUNNER_LIGHT }}" .github/workflows/rust-starter.yml; } \
  || die "the project workflow does not pass the runners from RUNNER_HEAVY and RUNNER_LIGHT"
grep -qF "runs-on-heavy: \${{ vars.RUNNER_HEAVY }}" .github/workflows/rust-starter-nightly.yml \
  || die "the nightly workflow does not pass runs-on-heavy from RUNNER_HEAVY"
grep -qF "runs-on-light: \${{ vars.RUNNER_LIGHT }}" .github/workflows/rust-starter-advisories.yml \
  || die "the advisories workflow does not pass runs-on-light from RUNNER_LIGHT"
for f in .github/workflows/rust-starter*.yml; do
  { grep -qF "private_git_key: \${{ secrets.PRIVATE_GIT_KEY }}" "$f" && grep -qF "private_git_url: \${{ vars.PRIVATE_GIT_URL }}" "$f"; } || die "$f does not pass the private git dependency"
done
echo "ok: the rendered workflows lint clean and pass skip-gates"

echo "== required checks only on a new repo"
cat > "$stub/gh" <<'GH'
#!/usr/bin/env bash
# A stand-in for gh: answers from $GH_CREATED, $GH_RULESETS and $GH_PROTECTED, never calls GitHub.
case "$*" in
  *"--jq .created_at"*) echo "$GH_CREATED" ;;
  *"--jq .default_branch"*) echo main ;;
  *"/rulesets --jq length"*)
    case $GH_RULESETS in
      free) echo '{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","status":"403"}'
        echo "gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)" >&2; exit 1 ;;
      down) echo "gh: Service Unavailable (HTTP 503)" >&2; exit 1 ;;
      *) echo "$GH_RULESETS" ;;
    esac ;;
  *"repos/demo/app --jq .private"*) echo "$GH_PRIVATE" ;;
  *"-X "* | "variable set "*) echo "$*" >> "$GH_CALLS" ;;
  *"/organization-variables?"*)
    [[ -n ${GH_ORG_RUNNER:-} ]] || { echo "gh: Validation Failed (HTTP 422)" >&2; exit 1; }
    echo "$GH_ORG_RUNNER" ;;
  *"/actions/variables/RUNNER_"*)
    v="GH_${2##*/}"; [[ -n ${!v:-} ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    echo "${!v}" ;;
  *"/protection"*)
    case $GH_PROTECTED in
      1) echo '{}' ;;
      0) echo "gh: Branch not protected (HTTP 404)" >&2; exit 1 ;;
      *) echo "gh: Must have admin rights to Repository. (HTTP 403)" >&2; exit 1 ;;
    esac ;;
  *) echo "stub gh: unexpected call: $*" >&2; exit 3 ;;
esac
GH
chmod +x "$stub/gh"
gh_now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
required() { # required CMD...: the contexts the dry run would require, comma-separated
  env GH_CREATED="$gh_now" GH_RULESETS=0 GH_PROTECTED=0 PATH="$stub:$PATH" "$@" --dry-run \
    | jq -r '[.rules[0].parameters.required_status_checks[] | select(.integration_id == 15368) | .context] | join(",")'
}
req=.config/scripts/require-checks.sh
GH_CREATED=2020-01-01T00:00:00Z GH_RULESETS=0 GH_PROTECTED=0 PATH=$stub:$PATH rejects "not a new repo" $req demo/app --dry-run
GH_CREATED=$gh_now GH_RULESETS=1 GH_PROTECTED=0 PATH=$stub:$PATH rejects "already has a ruleset" $req demo/app --dry-run
GH_CREATED=$gh_now GH_RULESETS=0 GH_PROTECTED=1 PATH=$stub:$PATH rejects "already has branch protection" $req demo/app --dry-run
GH_CREATED=$gh_now GH_RULESETS=0 GH_PROTECTED=403 PATH=$stub:$PATH rejects "cannot read branch protection" $req demo/app --dry-run
# A private repo on a free plan: say so, and that nothing blocks a merge, not that a ruleset exists.
for age in "$gh_now" 2020-01-01T00:00:00Z; do
  GH_CREATED=$age GH_RULESETS=free GH_PROTECTED=0 PATH=$stub:$PATH rejects "Nothing on GitHub blocks a merge there" $req demo/app
  if ! grep -q "does not offer rulesets" "$log" || grep -q "already has" "$log"; then cat "$log"; die "the free plan's 403 is misreported"; fi
done
GH_CREATED=$gh_now GH_RULESETS=down GH_PROTECTED=0 PATH=$stub:$PATH rejects "cannot read the rulesets" $req demo/app
protection() { env GH_CREATED=2020-01-01T00:00:00Z GH_RULESETS="$1" GH_PROTECTED="$2" PATH="$stub:$PATH" $req demo/app --status 2>&1; }
[[ $(protection free 0) == *"Nothing on GitHub blocks a merge"* && $(protection 0 0) == *"Nothing on GitHub blocks a merge"* \
  && $(protection 1 0) == *"has a ruleset or branch protection"* && $(protection 0 1) == *"has a ruleset or branch protection"* ]] || die "--status misreports merge protection"
[[ $(required $req demo/app) == "rust / check,rust / test,rust / msrv,rust / commits,rust / secrets,rust / guards" ]] \
  || die "require-checks would not require every rust-ci.yml job: $(required $req demo/app)"
for j in $(required $req demo/app | tr ',' '\n' | sed 's#^rust / ##'); do
  grep -q "^  $j:$" "$here/.github/workflows/rust-ci.yml" || die "require-checks requires $j, which rust-ci.yml does not have"
done
while read -r j; do
  [[ $j == docker || ,$(required $req demo/app), == *",rust / $j,"* ]] || die "rust-ci.yml job $j is not required by require-checks.sh"
done < <(sed -nE '/^jobs:/,$ s/^  ([a-z-]+):$/\1/p' "$here/.github/workflows/rust-ci.yml")
echo "ok: on a new repo it requires rust / check, test, msrv, commits, secrets and guards; it refuses an old or protected repo, and says when GitHub offers no protection"

echo "== setup-repo prints its plan, asks, then sets the runner variables"
calls="$stub/calls"
setup_repo() { # setup_repo ANSWER PRIVATE HEAVY LIGHT [ARG...]: the repo has these; its calls that change something go to $calls
  local answer=$1 private=$2 h=$3 l=$4; shift 4; : > "$calls"
  env -u CI GH_CALLS="$calls" GH_PRIVATE="$private" GH_RUNNER_HEAVY="$h" GH_RUNNER_LIGHT="$l" GH_RULESETS=free GH_PROTECTED=0 PATH="$stub:$PATH" \
    just setup-repo demo/app "$@" <<<"$answer"
}
own='["self-hosted","heavy"]'
rejects "is private and has no runner set" setup_repo y true "" ""
rejects "nothing changed" setup_repo n true "" "" --heavy "$own"
grep -qF "RUNNER_HEAVY: not set -> $own" "$log" || { cat "$log"; die "setup-repo did not print what it would change"; }
rejects "nothing changed" setup_repo "" true "" "" --heavy "$own"
rejects "is not a runner as JSON" setup_repo y true "" "" --heavy ubuntu-latest
[[ ! -s $calls && ! -e .git/hooks/pre-commit ]] || die "setup-repo changed something without a yes: $(cat "$calls")"
says "cost money on a private repo" setup_repo y true "" "$own" --heavy '"ubuntu-latest"' || { cat "$log"; die "setup-repo does not say that GitHub's machines cost money"; }
grep -q "Nothing on GitHub blocks a merge" "$log" && [[ -e .git/hooks/pre-commit ]] || { cat "$log"; die "setup-repo did not install the hooks or report merge protection"; }
[[ $(cat "$calls") == *'variable set RUNNER_HEAVY --repo demo/app --body "ubuntu-latest"'*'variable set RUNNER_LIGHT --repo demo/app --body "ubuntu-latest"'* ]] || die "setup-repo set the wrong variables: $(cat "$calls")"
says "RUNNER_LIGHT: not set -> \"ubuntu-latest\"" setup_repo y false "" "" || { cat "$log"; die "a public repo should get ubuntu-latest"; }
says "RUNNER_HEAVY stays" setup_repo y true "$own" "$own" || { cat "$log"; die "setup-repo did not keep what is set"; }
[[ ! -s $calls ]] || die "setup-repo wrote a variable that was already right"
GH_ORG_RUNNER=$own says "RUNNER_HEAVY stays" setup_repo y true "" "" || { cat "$log"; die "setup-repo does not see a runner the organization sets"; }
lefthook uninstall >/dev/null 2>&1; rm -f .git/hooks/{pre-commit,pre-push,commit-msg}
echo "ok: setup-repo changes nothing without a yes, names the cost, sets both variables, installs the hooks, reports merge protection"

echo "== guards: a project that loosened what checks it"
guard="$here/template/.config/scripts/guards-check.py" render="$stub/render"
git clone -q "$out" "$render"
guards() { uv run -q --no-project --python '>=3.11' "$guard" . "$render" "$@"; }
guards "$init" || die "the guards refused a fresh project"
echo '# mine' >> .config/scripts/typos.sh
rejects ".config/scripts/typos.sh is template-owned and differs" guards
printf '[files]\n".config/scripts/typos.sh" = ""\n' > guards.toml
rejects "needs a reason in words" guards
printf '[files]\n".config/scripts/typos.sh" = "our spelling tool needs another flag"\n' > guards.toml
guards || die "a listed file with a reason was refused"
printf '[file]\nx = "a real reason"\n' > guards.toml
rejects "unknown table" guards; reset "$init"
rm .claude/hooks/lint-changed.sh; rejects "lint-changed.sh is template-owned and is missing" guards; reset "$init"
rm .github/workflows/rust-starter-nightly.yml; guards || die "a deleted nightly workflow was refused"; reset "$init"
sed -i 's/period = "60s"/period = "90s"/' .config/nextest.toml; guards || die "a project-owned file in .config/ was refused"; reset "$init"
printf '[files]\n".github/workflows/rust-starter.yml" = "passes our own inputs"\n' > guards.toml
sed -i 's/^    with:$/&\n      coverage-floor: 90/' .github/workflows/rust-starter.yml
guards || die "a listed workflow with its own inputs was refused"
sed -i -E 's/@[0-9a-f]{40}/@0123456789012345678901234567890123456789/' .github/workflows/rust-starter.yml
rejects "must stay as rendered" guards; reset "$init"
# A second job, that calls a workflow of the project's own: refused until the file is listed.
wf=.github/workflows/rust-starter.yml
own_job() { # the shape real projects use: main skips what the merged pull request tested
  sed -i "s#^jobs:\$#jobs:\n  tested:\n    uses: ./.github/workflows/already-tested.yml#; s#^  rust:\$#&\n    needs: tested\n    if: \${{ !cancelled() \\&\\& needs.tested.outputs.tested != 'true' }}#" $wf
}
listed() { printf '[files]\n"%s" = "main skips what the pull request tested"\n' $wf > guards.toml; }
own_job; rejects "rust-starter.yml is template-owned and differs" guards
listed; guards || die "a listed workflow with a job of the project's own was refused"
commit "feat: own job"; owned=$(git rev-parse HEAD)
loosened() { # loosened WHY SED: the edit fails although the file is listed
  sed -i -E "$2" $wf; git diff --quiet && die "this edit changed nothing: $2"
  rejects "$1" guards; reset "$owned"
}
for cond in 'always()' "\${{ github.event.pull_request.draft == false }}" "needs.tested.outputs.tested != 'true'"; do
  sed -i "s@^    if: .*@    if: $cond@" $wf
  guards || die "a condition that depends on the run was refused: $cond"
  git diff --quiet && die "this edit changed nothing: $cond"; reset "$owned"
done
pin='uses: Rasbandit/rust-starter/.github/workflows/rust-ci.yml@'
loosened "must stay as rendered" "s|^    $pin|    # $pin|"
loosened "must stay as rendered" "s|^    $pin.*|    uses: ./.github/workflows/rust-ci.yml|"
loosened "must stay as rendered" "s|^    ($pin).*|    \\1main|"
loosened "must stay as rendered" "s|^    ($pin.*)|    \\1\\n  again:\\n    \\1|"
loosened "must stay as rendered" "s|^    ($pin).*|&\\n  again:\\n    \\1main|"
loosened "must stay as rendered" "s|^    ($pin.*)|    uses: ./.github/workflows/mine.yml\\n    # \\1\\n  unused:\\n    if: false\\n    \\1|"
loosened "may never run" 's@^    if: .*@    if: false@'
loosened "may never run" "s@^    if: .*@    if: \${{ 1 == 2 }}@"
loosened "may never run" "s@^    if: .*@    if: \${{ false \\&\\& needs.tested.outputs.tested }}@"
loosened "job .tested. has a condition" 's@^  tested:$@&\n    if: false@'
loosened "must still run on pull_request" 's@^  pull_request:$@  workflow_dispatch:@'
loosened "must still run on pull_request" 's@^  pull_request:$@&\n    branches: [none]@'
loosened "cannot be read as a workflow" 's@^jobs:$@jobs: [@'
reset "$init"
echo "ok: a listed workflow may add its own jobs; its one call of the starter stays, pinned, and runs"
for body in 'true' '@echo skipped' 'cargo clippy || true' '-cargo clippy' '# later' $'#!/bin/sh\n    set -e\n    exit 0'; do
  printf '\nlint:\n    %s\n' "$body" >> project.just
  rejects "recipe .lint. replaces" guards; reset "$init"
done
for body in 'cargo check' 'cargo clippy; true' 'cargo clippy || echo no'; do
  printf '\nlint:\n    %s\n' "$body" >> justfile; rejects "recipe .lint. replaces" guards; reset "$init"
done
printf '\nlint: nop\nnop:\n    true\n' >> justfile; rejects "recipe .lint. replaces" guards; reset "$init"
printf '\ncheck:\n    just typos\n' >> justfile; rejects "recipe .check. replaces" guards; reset "$init"
printf '\ncover-doc features="":\n    true\n' >> justfile; rejects "recipe .cover-doc. replaces" guards; reset "$init"
printf '\nexport SKIP_GATES := "lint,deny"\n' >> justfile; rejects "sets SKIP_GATES" guards; reset "$init"
# The starter's recipe word for word, run by something else.
printf "\n[script('true')]\ntypos:\n    typos\n" >> justfile; rejects "recipe .typos. replaces" guards; reset "$init"
for set in 'shell := ["true"]' 'working-directory := "docs"' 'no-cd' 'default-script' 'dotenv-override'; do
  printf '\nset %s\n' "$set" >> justfile; rejects "sets .${set%% *}., which changes how every gate runs" guards; reset "$init"
done
printf '\nset shell := ["bash", "-uc"]\nset dotenv-load\n' >> justfile
printf '[settings]\nshell = "our own recipes use arrays"\n' > guards.toml; guards || die "a listed setting was refused"; reset "$init"
printf '\nlint:\n    true\n' >> justfile; rejects "recipe .lint. replaces" guards
printf '[recipes]\nlint = "this repo has no Rust yet"\n' > guards.toml; guards || die "a listed recipe was refused"; reset "$init"
printf '\ntest: fmt-check\ncover base="x" floor="1":\n    cargo nextest run -p config\n' >> project.just; rejects "recipe .cover. replaces" guards
printf '[recipes]\ntest = "formatting only, for now"\ncover = "one crate, the rest needs a server"\n' > guards.toml
guards || die "listed overrides were refused"; reset "$init"
printf '\ntest_features := "--features fast"\nmine: lint\n    true\n' >> justfile; guards || die "the project's own recipe or variable was refused"; reset "$init"
rejects "cannot compare with origin/nowhere" guards origin/nowhere
for line in "clippy.unwrap_used = 'allow'" 'clippy.unwrap_used = { priority = 1, level = "allow" }' 'clippy.unwrap_used.level = "allow"'; do
  echo "$line" >> lints.toml; rejects "new clippy.unwrap_used = \"allow\" needs a reason" guards "$init"; reset "$init"
done
echo 'clippy.unwrap_used = "allow"' >> lints.toml
rejects "new clippy.unwrap_used = \"allow\" needs a reason" guards "$init"
sed -i 's/^clippy.unwrap_used.*/& # 12/' lints.toml; rejects "needs a reason" guards "$init"
sed -i 's/ # 12$/ # 12 old parser, being replaced/' lints.toml
guards "$init" || die "an allow with a reason was refused"
commit "feat: debt"; sed -i 's/ # 12 / # 13 /' lints.toml; rejects "Debt only goes down" guards HEAD
sed -i 's/ # 13 .*//' lints.toml; rejects "Debt only goes down" guards HEAD
sed -i '/unwrap_used/s/$/ # 3/' lints.toml; guards HEAD || die "a debt count that fell was refused"; reset "$init"
# An update that brings a new lint: `just debt` writes counts only, and that is its reason.
sed -i '/^clippy.string_slice/d' .config/lints.toml && commit "feat: older starter"; older=$(git rev-parse HEAD); git checkout -q "$init" -- .config
echo 'clippy.string_slice = "allow" # 4' >> lints.toml; guards "$older" || die "debt for a lint the update brought was refused"
rejects "needs a reason" guards "$init"; reset "$init"
# main paid debt off after this branch left it: that is not this branch's debt growing.
echo 'clippy.unwrap_used = "allow" # 5' >> lints.toml; commit "feat: debt"; left=$(git rev-parse HEAD)
sed -i 's/ # 5$/ # 2/' lints.toml; commit "fix: debt"; moved=$(git rev-parse HEAD); reset "$left"; commit "feat: branch"
guards "$moved" || die "a base that moved on was read as this branch's debt growing"; reset "$init"
printf '\n[advisories]\nignore = ["RUSTSEC-2021-0003"]\n' >> deny.toml; rejects "ignore of RUSTSEC-2021-0003 needs a reason" guards "$init"
rejects 'add: yanked = "deny"' guards "$init"; sed -i 's/^\[advisories\]$/&\nyanked = "deny"/' deny.toml
sed -i 's/^ignore = .*/ignore = [{ id = "RUSTSEC-2021-0003", reason = "we never call that function" }]/' deny.toml
guards "$init" || die "an ignore with a reason was refused"; reset "$init"
# The job: the commit it renders must be on the starter's main branch.
gstep=$(yq '.jobs.guards.steps[] | select(.id == "guards") | .run' "$ci")
# From a clean clone, as in 7a: a copy from a dirty tree records a commit that is nowhere.
side="$stub/side" && git clone -q "$here" "$side" 2>/dev/null
uvx copier copy --quiet --defaults --vcs-ref=HEAD -d project_name=demo "$side" "$stub/guarded"
(
  cd "$stub/guarded" && git init -q -b main && commit "feat: init"
  first=$(git rev-parse HEAD)
  guard_job() { env STARTER="$side" ANY_COMMIT="$1" BASE="" bash --noprofile --norc -eo pipefail -c "$gstep"; }
  guard_job true || die "the guards job refused a fresh project"
  # copier quotes a commit id that is all digits.
  sed -i -E "s/^_commit: (.*)/_commit: '\1'/" .copier-answers.yml; guard_job true || die "the guards job refused a quoted _commit"; reset "$first"
  echo '# mine' >> .config/jscpd.json; rejects "jscpd.json is template-owned" guard_job true; reset "$first"
  sed -i 's/^_commit: .*/_commit: 0123456789/' .copier-answers.yml; rejects "the starter has no commit" guard_job true
  sed -i 's/^_commit: .*/_commit: --help/' .copier-answers.yml; rejects "has no _commit" guard_job true; reset "$first"
  # A commit on another branch: the starter's own main is one commit behind it.
  git -C "$side" checkout -q -B main && git -C "$side" checkout -q -b off
  (cd "$side" && commit "feat: not merged") && off=$(git -C "$side" rev-parse HEAD) && git -C "$side" checkout -q main
  guard_job false || die "the guards job refused a commit on the starter's main branch"
  sed -i "s/^_commit: .*/_commit: $off/" .copier-answers.yml
  rejects "is not on the starter's main branch" guard_job false
)
echo "ok: template-owned files, replaced gates, unexplained allows and ignores, and rising debt fail; a reason in guards.toml lets one pass"

echo "== retired template paths: copier update would delete them, even a project's own ci.yml"
outputs() { git -C "$here" ls-tree -r --name-only "$1" -- template | sed -e 's#^template/##' -e 's#\.jinja$##' | sort -u; }
now=$(outputs HEAD)
for c in $(git -C "$here" rev-list --first-parent HEAD -- template); do
  while read -r p; do
    grep -qxF "  - \"$p\"" "$here/copier.yml" || die "$p (in $c) left template/: add it to _exclude in copier.yml"
    grep -qE "^ +\"[0-9a-f]{40} $p\"" .config/scripts/wiring-check.sh || die "$p (in $c) is not in wiring-check.sh retired"
    [[ $(git -C "$here" cat-file -t "$c:template/$p" 2>/dev/null) == blob ]] || continue # a .jinja render: 9b, 9d
    id=$(git -C "$here" show "$c:template/$p" | sed -E 's#[^ ]+/\.github/workflows/rust-ci\.yml(@[0-9a-f]+)?#RUST_CI#g' | git hash-object --stdin)
    grep -qF "\"$id $p\"" .config/scripts/wiring-check.sh || die "wiring-check.sh lacks $c's copy of $p ($id)"
  done < <(comm -23 <(outputs "$c") <(echo "$now"))
done
echo "ok: every path an older release wrote is excluded from copier's removal and known to just wiring"
grep -q 'config::VARS' docs/starter/rules.md || die "a new project's rules lost the sample-crate rules"

[[ -f .github/workflows/rust-starter-nightly.yml ]] || die "a new project lacks the nightly workflow"
git ls-files --error-unmatch fuzz/Cargo.lock >/dev/null || die "fuzz/Cargo.lock is not committed (nightly fuzzing would float)"
grep -qE '^channel = "[0-9]+\.[0-9]+\.[0-9]+"$' rust-toolchain.toml || die "rust-toolchain.toml must pin one release, not a channel"
[[ $(yq '.updates[] | select(.package-ecosystem == "github-actions") | .ignore[0].dependency-name' .github/dependabot.yml) == 'Rasbandit/rust-starter*' ]] \
  || die "Dependabot would move the starter's workflows to a commit the guards job refuses"
grep -q 'package-ecosystem: rust-toolchain' .github/dependabot.yml || die "nothing would move the pinned toolchain"
echo "== clean project passes every gate"
just check
just secrets
just msrv

echo "== 0 just check runs every gate and lists the failed ones"
fn_bad 'fn   spaced() {}' crates/app/src/main.rs
fn_bad $'#[cfg(test)]\nmod failing {\n    #[test]\n    fn fails() {\n        assert_eq!(super::LogFormat::parse("json"), None);\n    }\n}' crates/config/src/lib.rs
rejects "failed gates: fmt-check lint test" just check
SKIP_GATES=wiring,lints-check,fmt-check,lint,doc,deny,unused,dup,typos,env-check rejects "failed gates: test$" just check
grep -q "just lint: skipped (SKIP_GATES)" "$log" || die "SKIP_GATES did not say which gates it skipped"
reset "$init"

echo "== 1 copy-paste detector"
mkdir -p crates/config/src/dupes tests && fn_bad "$dupe" crates/config/src/dupes/a.rs && fn_bad "$dupe" tests/b.rs
rejects "Clone found" just dup
commit "feat: existing copies"
git update-ref refs/remotes/origin/main HEAD
just dup >"$log" 2>&1 || die "just dup failed on copies origin/main has"
grep -q 'Clone found' "$log" && die "just dup listed clones on a pass"
echo "ok: copies already on origin/main pass, without listing them"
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

echo "== 3a failures nobody would see: dropped errors, panics by another name, prints"
silent() { # silent LINT BODY: a function with BODY fails just lint, on LINT
  fn_bad "$(printf '/// Bad.\n#[must_use]\npub fn bad(text: &str) -> usize {\n%s\n    text.len()\n}' "$2")" crates/config/src/lib.rs
  rejects "clippy::${1//_/[-_]}" cargo clippy -p config --locked --message-format=json; reset "$init"
}
silent let_underscore_must_use '    let _ = std::fs::remove_file(text);'
silent unused_result_ok '    std::fs::remove_file(text).ok();'
silent string_slice '    assert_eq!(&text[..1], "a");'
silent unreachable '    if text.is_empty() { unreachable!("never") }'
silent print_stdout '    println!("{text}");'
silent print_stderr '    eprintln!("{text}");'
silent map_err_ignore '    let n: Result<u8, std::fmt::Error> = text.parse().map_err(|_| std::fmt::Error);
    if n.is_err() { return 0; }'
fn_bad $'#[cfg(test)]\nmod prints {\n    #[test]\n    fn shows() {\n        println!("in a test");\n    }\n}' crates/config/src/lib.rs
just lint || die "a print in a test failed just lint"
if grep -rnE '#!?\[(allow|expect)' crates/invariant; then die "crates/invariant needs an exception from a lint"; fi
reset "$init"
echo "ok: a dropped error, a hidden panic and a print fail; a print in a test passes; crates/invariant needs no exception"

echo "== 3b every library crate has a row in the shared-modules table; no secret in a log field"
new_crate
rejects "crates/extra" just modules
# In another cell or a longer name it is not its row.
printf '| Extras | \x60crates/extra-fast\x60 | |\n' >> docs/shared-modules.md
rejects "crates/extra" just modules
printf '| Extra | \x60crates/extra\x60 | |\n' >> docs/shared-modules.md
just modules || die "a crate with a row failed just modules"
reset "$init"
for bad in 'info!(password, "x")' 'warn!(user = 1, api_token = %t, "x")' 'error!("got {token:?}")' $'debug!(\n    a = f(b, (c)),\n    ?self.session_token,\n    "it ) broke"\n)'; do
  printf 'fn f() {\n    tracing::%s;\n}\n' "$bad" > crates/app/src/leak.rs
  rejects "leak.rs:2: " just log-fields
done
cat > crates/app/src/leak.rs <<'RS'
fn f() {
    info!(api_token_set = c.api_token.is_some(), "token");
    // info!(password, "x");
    info!(url = "http://x", token_len = token.len(), "{{token}} (secret, password)");
    parse(token, '"', secret);
    info!(kind = kind_of(token), "x");
    info!(has_cookie = cookie.is_some(), is_secret, "x");
    let x = "/* info!(password) */";
}
RS
just log-fields || die "just log-fields refused a harmless log line"
reset "$init"

echo "== 4 errors: only binaries use anyhow"
new_crate && sed -i 's/^config.workspace = true/config.workspace = true\nanyhow.workspace = true/' crates/extra/Cargo.toml
cargo generate-lockfile -q --offline
rejects "crate 'anyhow = .*' is explicitly banned" just deny; reset "$init"

echo "== 4a security advisories, on their own (the daily job)"
new_crate && sed -i 's/^config.workspace = true/remove_dir_all = "=0.5.3"/' crates/extra/Cargo.toml && cargo generate-lockfile -q
rejects "RUSTSEC-2023-0018" just deny advisories; reset "$init"
sed -i 's/^allow = \["Apache-2.0".*/allow = []/' .config/deny.toml
rejects "licenses FAILED" just deny
just deny advisories || die "the advisories check also judges licenses"
reset "$init"

echo "== 5 crate boundaries (only app and telemetry may depend on config)"
sed -i 's/^deny = \[/deny = [{ crate = "config", wrappers = ["app", "telemetry"], reason = "demo" },/' deny.toml
just deny
new_crate
rejects 'error\[banned\]' just deny; reset "$init"

echo "== 6 secret scanning on commit"
echo 'clean = 1' > clean.txt && git add clean.txt && lefthook run pre-commit --no-auto-install
printf 'token = "ghp_%s"\n' "$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 36)" > leak.txt
git add leak.txt
rejects "leaks found" lefthook run pre-commit --no-auto-install
mkdir -p "$log.bin" && ln -sf "$(command -v bash)" "$log.bin/bash"
PATH="$log.bin" .config/scripts/gitleaks-staged.sh 2>"$log" || die "pre-commit failed without gitleaks"
grep -q "CI still scans" "$log" || die "no warning when gitleaks is missing"
echo "ok: without gitleaks the pre-commit scan warns and passes"
reset "$init"

echo "== 6a git hooks: what a commit and a push check, installed for real, and nothing that compiles"
hookrepo=$(mktemp -d -p "$stub")
git clone -q "$out" "$hookrepo/r" 2>/dev/null
git init -q --bare "$hookrepo/up"
(
  cd "$hookrepo/r"
  git config user.name t && git config user.email t@example.com && git config commit.gpgsign false
  # shellcheck disable=SC2031 # only here
  unset CI
  rejects "not installed (no pre-commit). Run: lefthook install" .config/scripts/wiring-check.sh
  CI=true .config/scripts/wiring-check.sh || die "missing hooks failed the wiring check in CI"
  git config core.hooksPath .gone
  rejects "core.hooksPath is '.gone'.*Run: git config --unset core.hooksPath && lefthook install" .config/scripts/wiring-check.sh --hooks-installed
  git config --unset core.hooksPath
  says "Run: lefthook install" env CLAUDE_PROJECT_DIR="$PWD" bash -c "$(jq -r '.hooks.SessionStart[0].hooks[0].command' .claude/settings.json)" \
    || { cat "$log"; die "the SessionStart hook does not say that the git hooks are missing"; }
  lefthook install >/dev/null
  .config/scripts/wiring-check.sh || die "installed hooks are reported as missing"
  { git worktree add -q ../wt && (cd ../wt && .config/scripts/wiring-check.sh --hooks-installed); } || die "a worktree does not see the shared hooks"
  git worktree remove ../wt
  # Any cargo build, check or clippy in a hook would leave a target/.
  { git remote set-url origin ../up && git push -q origin HEAD:main 2>"$log"; } || { cat "$log"; die "a clean push was refused"; }
  printf 'fn   spaced() {}\n' >> crates/app/src/main.rs && git add -A && printf 'mod app;\n' > crates/app/src/other.rs
  rejects "not formatted (run: cargo fmt --all): crates/app/src/main.rs" git commit -m "feat: bad format"
  git checkout -q HEAD -- crates && git clean -fdq crates
  # Only the staged content counts, and only that file, not the modules it declares.
  printf 'fn   unstaged() {}\n' >> crates/telemetry/src/lib.rs
  { echo '// staged' >> crates/app/src/main.rs && git add crates/app && git commit -qm "feat: good format" 2>"$log"; } || { cat "$log"; die "an unstaged file failed the commit"; }
  git checkout -q -- crates
  echo 'It is teh end.' > note.md && git add note.md
  rejects "teh" git commit -m "docs: a typo"
  git rm -qf note.md
  rejects "bad commit subject" git commit --allow-empty -m "Bad subject"
  # What a commit made elsewhere (no hooks) brings in, the push refuses.
  bad() { # bad WHY SUBJECT FILE LINE
    local at; at=$(git rev-parse HEAD)
    printf '%s\n' "$4" >> "$3" && git add -A
    git update-ref HEAD "$(git commit-tree -p HEAD -m "$2" "$(git write-tree)")"
    rejects "$1" git push origin HEAD:main
    git reset -q --hard "$at"
  }
  bad "Diff in" "feat: x" crates/config/src/lib.rs 'fn   x() {}'
  bad "teh" "feat: x" note.md 'teh'
  bad "out of date" "feat: x" lints.toml 'rust.missing_docs = "deny"'
  bad "bad commit subject" "Bad subject" note.md 'fine'
  git push -q origin HEAD:main 2>"$log" || { cat "$log"; die "a good push was refused"; }
  # Subjects already on the remote are not judged again, and a deleted branch has none.
  git update-ref HEAD "$(git commit-tree -p HEAD -m "Bad but pushed" "HEAD^{tree}")"
  git update-ref refs/remotes/origin/main HEAD
  git commit -q --allow-empty -m "feat: next"
  zero=0000000000000000000000000000000000000000
  printf 'refs/heads/b %s refs/heads/b %s\n(delete) %s refs/heads/c %s\n' "$(git rev-parse HEAD)" "$zero" "$zero" "$(git rev-parse HEAD)" \
    | .config/scripts/commit-msg.sh --pushed origin || die "a push was refused for a commit the remote has"
  [[ ! -e target ]] || die "a git hook compiled something"
  { PATH="$log.bin" .config/scripts/typos.sh 2>"$log" && grep -q "CI still checks" "$log"; } || die "the typos hook failed without typos"
)
echo "ok: hooks check format, spelling, secrets, lints drift and subjects, without compiling; missing hooks are reported outside CI"

echo "== 7 settings and secrets"
sed -i 's/^API_TOKEN=$/API_TOKEN=tok-real-value/' .env.schema
rejects "sensitive items must have no value" just env-check; reset "$init"
sed -i 's/^LOG_FILTER=info$/LOG_FILTER=info # @sensitive/' .env.schema
rejects "sensitive items must have no value" just env-check; reset "$init"
sed -i '/^\.env/d' .gitignore
rejects "must ignore .env.local" just wiring; reset "$init"
printf '\n# New.\nNEW_SETTING=\n' >> .env.schema
rejects ".env.schema and config::VARS differ" just test; reset "$init"
printf 'json\n' > "$log.fmt"
says '^{"timestamp"' env LOG_FORMAT_FILE="$log.fmt" cargo run -q || die "LOG_FORMAT_FILE did not switch to JSON logs"
says 'api_token_set=true' env API_TOKEN=tok-plain cargo run -q || die "a plain env var did not reach the app"
rejects "set API_TOKEN or API_TOKEN_FILE, not both" env API_TOKEN=a API_TOKEN_FILE="$log.fmt" cargo run -q
echo "ok: NAME_FILE and plain env vars reach the app without Varlock"
# A stub stands in for Varlock, so the recipe project recipes build on is checked without it.
vl=$(mktemp -d -p "$stub")
cat >"$vl/varlock" <<'STUB'
#!/bin/sh
if [ "$1" = --version ]; then echo "$STUB_VERSION"; else printf '<%s>' "$@"; fi
STUB
chmod +x "$vl/varlock"
want=$(sed -n 's/^varlock_version := "\(.*\)"$/\1/p' .config/starter.just)
says '<run><--filter=#web><--inject><vars><--><echo><hi>' env PATH="$vl:$PATH" STUB_VERSION="$want" just varlock-run '#web' echo hi || die "varlock-run did not pass the filter and command"
says '<run><--inject><vars><--><cargo><run><-q>' env PATH="$vl:$PATH" STUB_VERSION="$want" just run -q || die "just run must go through varlock unfiltered"
rejects "varlock $want wanted, found '0.0.0'" env PATH="$vl:$PATH" STUB_VERSION=0.0.0 just varlock-run '' true
# Each argument must reach the command as one word, never re-read by a shell.
sub="\$(touch pwned)"
says "<run><--inject><vars><--><printf><%s|><a b><$sub>" env PATH="$vl:$PATH" STUB_VERSION="$want" just varlock-run '' printf '%s|' 'a b' "$sub" || die "varlock-run split or ran an argument"
[[ ! -e pwned ]] || die "varlock-run ran \$(...) from an argument"
says "<run><--filter=#it's><--inject>" env PATH="$vl:$PATH" STUB_VERSION="$want" just varlock-run "#it's" true || die "varlock-run broke on a quote in the filter"
says '<cargo><run><--><--name><x y>' env PATH="$vl:$PATH" STUB_VERSION="$want" just run -- --name 'x y' || die "just run split an argument"
echo "ok: varlock-run checks the version and passes the filter and command; just run uses it"
if command -v varlock >/dev/null; then
  echo "API_TOKEN=exec(\`echo tok-from-a-local-command\`)" > .env.local
  git check-ignore -q .env.local || die ".env.local is not ignored"
  says 'api_token_set=true' just run || die "just run did not pass the .env.local value"
  LOG_FORMAT=xml just run >"$log" 2>&1 && die "varlock accepted an invalid LOG_FORMAT"
  says '^{"timestamp"' env LOG_FORMAT=json just run || die "a shell env var did not win over the files"
  says '^LOG_FILTER=info$' env -u API_TOKEN just varlock-run LOG_FILTER env || die "varlock-run --filter dropped the variable it names"
  grep -q '^API_TOKEN=' "$log" && die "varlock-run --filter passed a variable it does not name"
  rm .env.local
  echo "ok: just run takes values from a command in .env.local; the shell wins; types are checked"
else
  echo "skip: varlock not installed, just run not exercised"
fi

echo "== 7a optional container files (docker=true): env names in step, hadolint"
for f in Dockerfile compose.yaml .env.example .dockerignore .hadolint.yaml; do [[ ! -e $f ]] || die "docker=false wrote $f"; done
dock="$out.docker"
# From a clean clone: a copy from a dirty tree records a commit that copier update cannot find.
git clone -q "$here" "$dock.tpl"
uvx copier copy --quiet --defaults --vcs-ref=HEAD -d project_name=demo -d docker=true "$dock.tpl" "$dock"
(
  cd "$dock"
  git init -q -b main && git add -A && git -c commit.gpgsign=false commit -qm "feat: init"
  grep -q 'docker: true' .github/workflows/rust-starter.yml || die "docker=true did not turn on the CI docker job"
  grep -q 'package-ecosystem: docker' .github/dependabot.yml || die "docker=true did not add the Dependabot docker entry"
  grep -qE '^FROM .+@sha256:[0-9a-f]{64}' Dockerfile || die "a base image is not pinned by digest"
  grep -vqE '@sha256:[0-9a-f]{64}' <<<"$(grep -E '^FROM [^ ]*[:/]' Dockerfile)" && die "a base image is not pinned by digest"
  just docker-check
  [[ $(required .config/scripts/require-checks.sh demo/app) == *",rust / docker" ]] || die "require-checks with docker=true does not require rust / docker"
  undo() { git checkout -q -- . && git clean -fdq; }
  sed -i "s/^    image: .*/&\n    labels: { team: \${TEAM} }/" compose.yaml
  rejects ".env.example does not list" just docker-check; undo
  echo 'STALE=1' >> .env.example
  rejects "compose.yaml never uses" just docker-check; undo
  sed -i 's/^      LOG_FORMAT: json$/&\n      LOG_FILTR: debug/' compose.yaml
  rejects "LOG_FILTR is set for the container but" just docker-check; undo
  sed -i 's/^    environment:$/    environment: [LOG_FORMAT=json]/' compose.yaml
  rejects "environment: as a block" just docker-check; undo
  printf 'ENV TZ=UTC \\\n    API_TOKN=x\n' >> Dockerfile
  rejects "API_TOKN is set for the container but" just docker-check; undo
  sed -i '/^\.env$/d' .gitignore
  rejects "must ignore .env" just docker-check; undo
  # Dependabot moves the toolchain and the images in separate pull requests.
  sed -i 's/^channel = .*/channel = "1.99.0"/' rust-toolchain.toml
  rejects "rust-toolchain.toml pins Rust 1.99.0, the Dockerfile builds with" just docker-check; undo
  sed -i -E 's/^(FROM rust:[0-9.]+)[^@]*/\1-slim-bookworm/' Dockerfile
  rejects "is built on Debian 12 and runs on Debian 13" just docker-check; undo
  sed -i -E 's/^FROM gcr.io[^ ]*/FROM debian:bookworm-slim/' Dockerfile
  rejects "is built on Debian 13 and runs on Debian 12" just docker-check; undo
  sed -i -E 's/^FROM gcr.io[^ ]*/FROM debian:trixie-slim/' Dockerfile
  just docker-check; undo
  # Another builder or runtime is the project's own choice: nothing to compare.
  sed -i -E 's/^FROM rust:[^ ]*/FROM example.com\/builder:1/; s/^FROM gcr.io[^ ]*/FROM scratch/' Dockerfile
  just docker-check; undo
  # The same drift written another way is still caught; a setup with nothing to compare still passes.
  versions() { # versions WANT CHANNEL-LINE BUILDER RUNTIME: WANT is pass or the message, - keeps a line
    [[ $2 == - ]] || sed -i "s|^channel = .*|$2|" rust-toolchain.toml
    [[ $3 == - ]] || sed -i -E "s|^FROM rust:.*|$3 AS chef|" Dockerfile
    [[ $4 == - ]] || sed -i -E "s|^FROM gcr.io.*|FROM $4|" Dockerfile
    if [[ $1 == pass ]]; then just docker-check || die "docker-check refused: $*"; else rejects "$1" just docker-check; fi
    undo
  }
  now=$(sed -nE 's/^channel = "(.*)"$/\1/p' rust-toolchain.toml)
  for line in "channel = '1.99.0'" 'channel="1.99.0"' 'channel = "1.99.0" # why' 'channel = "1.99"'; do versions "pins Rust 1.99" "$line" - -; done
  versions 'has no channel = "1.2.3"' '' - -
  for from in 'FROM rust:1.99.0' 'FROM rust:1.99-slim-trixie' 'FROM rust:1.99.0-alpine3.22' 'from rust:1.99.0-slim-trixie' \
    "FROM --platform=\$BUILDPLATFORM docker.io/library/rust:1.99.0-trixie" "ARG RUST=1.99.0\nFROM rust:\${RUST}-slim-trixie" \
    "FROM rust:\${RUST:-1.99.0}-slim-trixie" "FROM rust:$now-slim-trixie AS first\nFROM rust:1.99.0-slim-trixie"; do
    versions "the Dockerfile builds with 1.99" - "$from" -
  done
  versions "names no version" - 'FROM rust:slim-trixie' -
  for runtime in debian:12-slim gcr.io/distroless/cc-debian12; do versions "runs on Debian 12" - - "$runtime"; done
  versions pass 'channel = "stable"' - -
  versions pass 'channel = "nightly-2026-12-01"' 'FROM rustlang/rust:nightly-slim' -
  for from in "FROM rust:$now" "FROM rust:$now-slim" "FROM rust:${now%.*}-slim-trixie" "ARG RUST=$now\nFROM rust:\$RUST-slim-trixie"; do versions pass - "$from" -; done
  versions pass - "FROM rust:$now-alpine" gcr.io/distroless/static-debian13:nonroot
  versions pass - "FROM rust:$now-alpine" debian:trixie-slim
  for runtime in gcr.io/distroless/static-debian12:nonroot debian:stable-slim debian:13-slim; do versions pass - - "$runtime"; done
  echo 'STALE=1' >> .env.example && sed -i "s/^    init: true\$/    init: true # \${STALE}/" compose.yaml
  rejects "compose.yaml never uses" just docker-check; undo
  sed -i "s/^    image: .*/&\n    labels: { note: \"see #1 \${TEAM}\" }/" compose.yaml
  rejects "uses \${TEAM}, which .env.example does not list" just docker-check; undo
  echo 'STALE=1' >> .env.example && sed -i "s/^    image: .*/&\n    labels: { note: it's here } # \${STALE}/" compose.yaml
  rejects "compose.yaml never uses" just docker-check; undo
  rm Dockerfile
  rejects "there is no Dockerfile: run copier copy" just docker-check; undo
  if command -v hadolint >/dev/null; then
    just hadolint
    echo 'USER root' >> Dockerfile
    rejects "DL3002" just hadolint; undo
  else
    echo "skip: hadolint not installed"
  fi
  echo '# mine' >> Dockerfile && git add -A && git -c commit.gpgsign=false commit -qm "feat: my Dockerfile"
  uvx copier update --quiet --defaults --vcs-ref=HEAD -d docker=false
  grep -q '^# mine' Dockerfile && [[ -f compose.yaml && -f .env.example ]] || die "copier update with docker=false deleted container files"
)
adopted="$out.docker.adopt" && mkdir -p "$adopted/src"
(
  cd "$adopted"
  printf '[package]\nname = "adopted"\nversion = "0.1.0"\nedition = "2024"\n' > Cargo.toml && echo 'fn main() {}' > src/main.rs
  git init -q -b main && git add -A && git -c commit.gpgsign=false commit -qm "feat: ours"
  uvx copier copy --quiet --overwrite --defaults --vcs-ref=HEAD -d project_name=adopted -d adopt=true -d docker=true "$dock.tpl" .
  for f in Dockerfile compose.yaml .env.example .dockerignore .hadolint.yaml docs/starter/docker.md; do [[ ! -e $f ]] || die "adopting with docker=true wrote $f"; done
  grep -q 'docker: true' .github/workflows/rust-starter.yml && die "adopting with docker=true turned on the CI docker job"
  .config/scripts/docker-check.sh || die "docker-check failed in an adopted project"
)
echo "ok: docker=false writes no container files; docker=true pins images, and its env names stay in step"

echo "== 8 commit messages"
commit "feat: add login" && .config/scripts/commit-msg.sh --range "$init" HEAD
commit "Added login"
rejects "bad commit subject" .config/scripts/commit-msg.sh --range "$init" HEAD
echo "feat: add login" > msg && .config/scripts/commit-msg.sh msg
echo "Added login" > msg
rejects "bad commit subject" .config/scripts/commit-msg.sh msg
echo "feat: add login with a subject that runs past fifty chars" > msg
rejects "bad commit subject" .config/scripts/commit-msg.sh msg
reset "$init"
bump="build(deps): bump tracing-subscriber from 0.3.18 to 0.3.19"
git -c commit.gpgsign=false commit -q --allow-empty --author "dependabot[bot] <bot@example.com>" -m "$bump"
commit 'Revert "feat: add login with a long enough subject"'
commit 'Revert "Revert "feat: add login""'
commit 'Reapply "feat: add login"'
.config/scripts/commit-msg.sh --range "$init" HEAD
echo 'Revert "Revert "feat: add login""' > msg && .config/scripts/commit-msg.sh msg
echo "ok: a Dependabot subject and git revert subjects (a revert of a revert too) pass in CI and the hook"
commit 'Revert "Revert "anything at all""'
rejects "bad commit subject" .config/scripts/commit-msg.sh --range "$init" HEAD; reset "$init"
commit "$bump"
rejects "bad commit subject" .config/scripts/commit-msg.sh --range "$init" HEAD; reset "$init"
commit 'Revert "anything at all"'
rejects "bad commit subject" .config/scripts/commit-msg.sh --range "$init" HEAD; reset "$init"
commit "Merge whatever I want"
rejects "bad commit subject" .config/scripts/commit-msg.sh --range "$init" HEAD; reset "$init"

echo "== 9 template-owned and project-owned files"
sed -i 's/^rust.unsafe_code = "forbid"/rust.unsafe_code = "allow"/' Cargo.toml
rejects "out of date" just lints-check; reset "$init"
new_crate && sed -i '/^\[lints\]/,$d' crates/extra/Cargo.toml
rejects "workspace = true" just lints-check; reset "$init"
printf '[profile.bench]\nlto = true\n' >> Cargo.toml
rejects "above the line" just lints
grep -q '^lto = true' Cargo.toml || die "just lints deleted content after its block"
reset "$init"
sed -i 's/^\[workspace.dependencies\]/\n[profile.bench]\nlto = true\n\n\n[workspace.dependencies]/' Cargo.toml
cp Cargo.toml Cargo.toml.want && just lints
cmp Cargo.toml Cargo.toml.want || die "just lints rewrote content above its block"
echo "ok: just lints keeps everything above its block, blank lines included"
reset "$init"
above() { awk -v t="$1" '/^\[workspace.dependencies\]/ { printf "%s\n\n", t } { print }' Cargo.toml > Cargo.new && mv Cargo.new Cargo.toml; }
above $'[workspace.lints.rust]\nmissing_docs = "warn"\n[workspace.lints.clippy] # ours\nexit = "deny"'
just lints && just lints-check
grep -qx 'clippy.exit = "deny"' lints.toml || die "just lints dropped a lint under a commented header"
echo "ok: lints under a header with a comment move to lints.toml"
reset "$init"
above $'[workspace.lints.rust]\nunexpected_cfgs = { level = "warn", check-cfg = [\n  "cfg(x)",\n] }'
cp Cargo.toml Cargo.toml.want
rejects "cannot move" just lints
{ cmp Cargo.toml Cargo.toml.want && git diff --exit-code lints.toml; } || die "just lints wrote after refusing"
reset "$init"
above $'[workspace.lints.clippy]\n  print_stdout = "deny"'
rejects "cannot move" just lints; reset "$init"
above $'[ workspace.lints.clippy ] # spaced\n# Our CLI prints on purpose.\nprint_stdout = "allow"\n\n[workspace.lints.rust]\n# nothing yet'
just lints && just lints-check
grep -qx 'clippy.print_stdout = "allow"' lints.toml || die "just lints dropped a lint under a spaced header"
grep -qx '# Our CLI prints on purpose.' lints.toml || die "just lints dropped a comment in a moved table"
if grep -qE '^\[ *workspace\.lints\.' Cargo.toml; then die "just lints left a spaced or empty lint table above its block"; fi
echo "ok: spaced headers and empty tables move or go; comments in a moved table are kept"
reset "$init"
echo 'rust.missing_docs = "deny"' >> lints.toml && just lints
owned=(clippy.toml deny.toml guards.toml lefthook.yml docs/shared-modules.md docs/brief.md crates/app/Cargo.toml AGENTS.md CLAUDE.md
  justfile .gitignore rust-toolchain.toml rustfmt.toml .editorconfig .config/nextest.toml .github/dependabot.yml .claude/settings.json .env.schema
  fuzz/Cargo.toml .cargo/mutants.toml)
for f in "${owned[@]}"; do echo '# mine' >> "$f"; done
echo '# local edit' | tee -a docs/starter/rules.md .config/{starter.just,lefthook.yml,lints.toml,deny.toml} >/dev/null
commit "chore: local edits"
mine=$(git rev-parse HEAD)
uvx copier recopy --quiet --defaults --overwrite --vcs-ref=HEAD
git diff --exit-code "$mine" -- Cargo.toml lints.toml "${owned[@]}"
if grep -q 'local edit' docs/starter/rules.md .config/{starter.just,lefthook.yml,lints.toml,deny.toml}; then die "copier kept a local edit to a template-owned file"; fi
echo "ok: copier recopy keeps project-owned files (AGENTS.md, .claude/settings.json, justfile...) and resets template-owned ones"
reset "$init"

echo "== 9a adopt an existing project: copier copy --overwrite keeps its files"
adopt="$out.adopt" && mkdir -p "$adopt/.github/workflows" "$adopt/.claude"
(
  cd "$adopt"
  printf '# Our rules\n' > AGENTS.md; printf '@AGENTS.md\n' > CLAUDE.md; printf 'build:\n    echo ours\n' > justfile
  printf 'target\n' > .gitignore; printf '[toolchain]\nchannel = "1.100.0"\ntargets = ["wasm32-unknown-unknown"]\n' > rust-toolchain.toml
  printf 'max_width = 120\n' > rustfmt.toml; printf '{ "hooks": {} }\n' > .claude/settings.json
  mkdir -p .config scripts && printf '[profile.default]\nslow-timeout = "1m"\n' > .config/nextest.toml
  printf 'pre-commit:\n  jobs:\n    - run: echo ours\n' > lefthook.yml
  printf '#!/bin/sh\necho ours\n' > scripts/commit-msg.sh
  printf 'version: 2\nupdates: []\n' > .github/dependabot.yml
  printf 'name: ci\non: push\nconcurrency: { group: "ci-%s" }\njobs: {}\n' "\${{ github.ref }}" > .github/workflows/ci.yml
  git init -q -b main && git add -A && git -c commit.gpgsign=false commit -qm "feat: ours"
  uvx copier copy --quiet --defaults --overwrite --vcs-ref=HEAD -d project_name=demo -d adopt=true "$here" .
  git diff --exit-code || die "adopting overwrote a project file"
  for f in crates fuzz docs/brief.md .env.schema .cargo/mutants.toml .github/workflows/rust-starter-nightly.yml; do
    [[ ! -e $f ]] || die "adopting wrote $f"
  done
  if grep -E "config::VARS|crates/telemetry|lets only .app." docs/starter/rules.md; then die "adopted rules name the sample crates"; fi
  grep -q "ban .anyhow. in .deny.toml." docs/starter/rules.md || die "adopted rules lost the anyhow rule"
  [[ -f .config/starter.just && -f .github/workflows/rust-starter.yml ]] || die "adopting skipped template files"
  rejects "justfile must contain: import '.config/starter.just'" .config/scripts/wiring-check.sh
  for gap in "link docs/starter/rules.md" "must ignore .env.local" "lefthook.yml must extend"; do
    grep -q "$gap" "$log" || die "wiring did not list: $gap"
  done
)
echo "ok: adopting keeps AGENTS.md, justfile, lefthook.yml, scripts/, nextest.toml, ci.yml, toolchain, settings; no sample crates; wiring lists what to connect"

echo "== 9b copier update from the first release (ea66d1c), and adoption with an existing deny.toml"
old="$out.old" && mkdir "$old"
(
  cd "$old"
  uvx copier copy --quiet --defaults --vcs-ref=ea66d1c -d project_name=demo "$here" .
  cargo generate-lockfile -q --offline
  git init -q -b main && git add -A && git -c commit.gpgsign=false commit -qm "feat: init"
  uvx copier update --quiet --defaults --vcs-ref=HEAD
  grep -q '^\[licenses\]' deny.toml || die "test setup: the old deny.toml should keep its own tables"
  rejects "justfile must contain: import '.config/starter.just'" .config/scripts/wiring-check.sh
  grep -q ".github/workflows/ci.yml is an unchanged copy" "$log" || die "wiring did not list the old template ci.yml"
  git rm -q .github/workflows/ci.yml
  # The migration the CHANGELOG describes: the new justfile, the rules link, the .gitignore lines.
  cp "$here/template/justfile" justfile
  printf '\nRead docs/starter/rules.md.\n' >> AGENTS.md
  printf '.env.local\n.env.*.local\n' >> .gitignore
  cp "$here/template/lefthook.yml" lefthook.yml
  .config/scripts/wiring-check.sh
  rejects "run 'just lints'" just lints-check
  just lints
  grep -q '^[a-z]' lints.toml && die "lints moved from the old Cargo.toml duplicate the template: $(cat lints.toml)"
  just debt # the old sample crates predate some lints
  says 'deny: deny.toml replaces \[licenses\]' just deny || die "just deny did not say which tables deny.toml replaces"
  just check
  rejects "set rust-version" just msrv
)
echo "ok: an old project updates; its lints move, its deny.toml tables win, msrv says what is missing"

echo "== 9d copier update from the previous release (1eebbc8) keeps an edited project.just"
mkdir "$out.old/prev"
(
  cd "$out.old/prev"
  uvx copier copy --quiet --defaults --vcs-ref=1eebbc8 -d project_name=demo "$here" .
  printf 'hello:\n    echo hello\n' >> project.just
  cp .github/workflows/ci.yml "$log.oldci"
  printf 'name: ci\non: push\njobs: {}\n' > .github/workflows/ci.yml && cp .github/workflows/ci.yml "$log.ci"
  echo '# mine' >> scripts/debt.sh
  git init -q -b main && git add -A && git -c commit.gpgsign=false commit -qm "feat: init"
  uvx copier update --quiet --defaults --vcs-ref=HEAD
  grep -q '^hello:' project.just || die "copier update deleted or reset project.just"
  cmp .github/workflows/ci.yml "$log.ci" || die "copier update deleted or changed the project's own ci.yml"
  grep -q '^# mine' scripts/debt.sh || die "copier update deleted an edited old scripts/ copy"
  rejects "lefthook.yml must extend" .config/scripts/wiring-check.sh
  grep -q "scripts/lints.sh is an unchanged copy" "$log" || die "wiring did not list an unchanged old scripts/ copy"
  if grep -E "(ci.yml|debt.sh) is an unchanged" "$log"; then die "wiring listed a file the project changed"; fi
  cp "$log.oldci" .github/workflows/ci.yml
  rejects ".github/workflows/ci.yml is an unchanged copy" .config/scripts/wiring-check.sh
)
echo "ok: an update from the previous release keeps project.just, the project's ci.yml and edited scripts; wiring lists the stale copies"

echo "== 9c copier update keeps the sample crates, fuzz/ and docs/brief.md a first copy wrote"
(
  cd "$out.old" && git clone -q "$here" tpl && cd tpl
  echo 'one more rule' >> template/docs/starter/rules.md.jinja && git -c commit.gpgsign=false commit -qam "feat: next"
  cd .. && mkdir p && cd p
  uvx copier copy --quiet --defaults --vcs-ref=HEAD~1 -d project_name=demo ../tpl .
  git init -q -b main && echo '// mine' >> crates/telemetry/src/lib.rs && git add -A && git -c commit.gpgsign=false commit -qm init
  uvx copier update --quiet --defaults --vcs-ref=HEAD
  grep -q 'one more rule' docs/starter/rules.md || die "copier update did not bring the new rule"
  git diff --exit-code -- crates fuzz docs/brief.md || die "copier update changed the sample crates"
  grep -q '// mine' crates/telemetry/src/lib.rs || die "copier update lost a project edit"
  git add -A && git -c commit.gpgsign=false commit -qm update
  uvx copier update --quiet --defaults --vcs-ref=HEAD -d adopt=true
  git diff --exit-code -- crates fuzz docs/brief.md .env.schema .cargo/mutants.toml \
    || die "copier update -d adopt=true deleted or changed project files"
  echo '# mine' >> .github/workflows/rust-starter-nightly.yml && git add -A && git -c commit.gpgsign=false commit -qm mine
  uvx copier update --quiet --defaults --vcs-ref=HEAD -d nightly=false
  grep -q '^# mine' .github/workflows/rust-starter-nightly.yml || die "copier update -d nightly=false deleted the project's nightly workflow"
)
echo "ok: an update refreshes template-owned files and leaves crates/, fuzz/, docs/brief.md alone, also when it turns adopt or nightly off"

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
reset "$init" && git update-ref refs/remotes/origin/main HEAD
new_crate
# Cargo calls a name ambiguous only when the crate's own dependencies hold the other one: telemetry brings itoa.
sed -i 's/^name = "extra"/name = "itoa"/; s/^config\.workspace/telemetry.workspace/' crates/extra/Cargo.toml && cargo generate-lockfile -q --offline
rejects "specification .itoa. is ambiguous" cargo clippy -p itoa --locked # else pick another dependency's name
fn_bad 'fn unused_helper() -> u8 { 1 }' crates/extra/src/lib.rs && commit "feat: a crate named like a dependency"
rejects "never used" hook
grep -qx 'lint-changed: cargo clippy -p itoa' "$log" || { cat "$log"; die "hook did not lint only the crate named like a dependency"; }
echo "ok: the hook lints a crate that shares its name with a dependency"
reset "$init" && git update-ref refs/remotes/origin/main HEAD
echo '# a shared change' >> lints.toml
if ! hook 2>"$log" || ! grep -q "shared files changed (lints.toml" "$log" || grep -q "cargo clippy" "$log"; then
  cat "$log"; die "a shared change made the Stop hook lint the workspace"
fi
says '^lint-changed: cargo clippy --workspace$' .config/scripts/lint-changed.sh --shared-all || die "--shared-all did not lint the workspace"
echo "ok: a shared change: the Stop hook says to run just lint; --shared-all lints the workspace"
git update-ref -d refs/remotes/origin/main; reset "$init"
says '^lint-changed: no origin/main: cargo clippy --workspace$' .config/scripts/lint-changed.sh --shared-all \
  || { cat "$log"; die "without origin/main --shared-all did not lint the workspace"; }
printf '\nlint_features := "--features no-such-feature"\n' >> justfile
rejects "no-such-feature" .config/scripts/lint-changed.sh --shared-all
reset "$init"
# Quoted the way `just lint` (a shell) reads it: one --features value holding two features.
printf "\nlint_features := \"--features 'app/dhat-heap telemetry/otel'\"\n" >> justfile
.config/scripts/lint-changed.sh --shared-all >"$log" 2>&1 \
  || { cat "$log"; die "lint-changed split a quoted lint_features unlike just lint"; }
reset "$init"
printf '\nlint_features := "--features no-such-feature"\nlint_changed_features := ""\n' >> justfile
.config/scripts/lint-changed.sh --shared-all >"$log" 2>&1 || { cat "$log"; die "lint-changed ignores lint_changed_features"; }
reset "$init"
echo "ok: lint-changed uses the project's lint_features, quoted as just lint reads it"
single="$out.old/single" && mkdir -p "$single/src" "$single/.config"
cp -R .config/scripts "$single/.config/"
(
  cd "$single"
  printf '[package]\nname = "single"\nversion = "0.1.0"\nedition = "2024"\n\n[workspace]\n' > Cargo.toml
  echo '//! Single.' > src/lib.rs && cargo generate-lockfile -q --offline
  git init -q -b main && git add -A && git -c commit.gpgsign=false commit -qm "feat: init"
  git update-ref refs/remotes/origin/main HEAD
  echo 'fn unused_helper() {}' >> src/lib.rs
  rejects "never used" .config/scripts/lint-changed.sh
)
echo "ok: without origin/main --shared-all lints the workspace; a root package's src/ change is linted"

echo "== 13 debt mode"
just debt && git diff --exit-code lints.toml
fn_bad 'pub fn a() -> u8 { "1".parse().unwrap() }' crates/config/src/lib.rs
fn_bad 'pub fn b() -> u8 { "2".parse().unwrap() }' crates/config/src/lib.rs
rejects 'used .unwrap()' just lint
fn_bad $'#[cfg(not(feature = "otel"))]\n#[must_use]\npub fn c() -> u8 { "3".parse().unwrap() }' crates/telemetry/src/lib.rs
fn_bad $'/// See [`Missing`].\n#[must_use]\npub const fn d(on: bool) -> bool { on }' crates/config/src/lib.rs
rejects 'unresolved link' just doc
just debt 2>"$log"
grep -qx 'clippy.unwrap_used = "allow" # 3' lints.toml || { cat lints.toml; die "debt count (with the no-feature pass)"; }
grep -qx 'rustdoc.broken_intra_doc_links = "allow" # 1' lints.toml || { cat lints.toml; die "debt missed a rustdoc lint"; }
grep -q "WARNING clippy.fn_params_excessive_bools is tuned by 'max-fn-params-bools'" "$log" || { cat "$log"; die "no threshold warning"; }
just lint 2>&1 | tee "$log" >/dev/null
just doc
rebuilt=$(grep -E '^\s*Checking ' "$log" | grep -vE 'Checking (app|config|invariant|telemetry) ' || true)
[[ -z $rebuilt ]] || die "just lint rebuilt dependencies after just debt: $rebuilt"
echo "ok: debt lists clippy, rustdoc and no-feature lints with counts, warns on threshold lints, rebuilds no dependency"
reset "$init"

echo "== 14 minimum Rust version"
sed -i 's/^rust-version = "\([^"]*\)"/rust-version = "\1" # MSRV/' Cargo.toml
just msrv >/dev/null 2>&1 || die "just msrv broke on a trailing comment"
reset "$init"
fn_bad 'pub fn lock(f: &std::fs::File) -> std::io::Result<()> { f.lock() }' crates/config/src/lib.rs
rejects file_lock just msrv; reset "$init"
says 'check --workspace --all-targets --all-features --locked' just -n msrv || { cat "$log"; die "msrv does not build all features by default"; }
# Two features that exclude each other: --all-features cannot build, the project's lint_features can.
printf '\n[features]\ndev = []\nstaging = []\n' >> crates/config/Cargo.toml
printf '\n#[cfg(all(feature = "dev", feature = "staging"))]\ncompile_error!("pick one server");\n' >> crates/config/src/lib.rs
rejects "pick one server" just msrv
printf '\nlint_features := "--features config/staging"\n' >> justfile
just msrv >"$log" 2>&1 || { cat "$log"; die "msrv ignores the project's lint_features"; }
fn_bad $'#[cfg(feature = "dev")]\nfn only_in_dev() {}' crates/config/src/lib.rs
just lint >"$log" 2>&1 || { cat "$log"; die "the staging build has no dev code"; }
printf '\nlint_also := " ; -p config --features dev"\n' >> justfile
rejects "only_in_dev" just lint
grep -q 'cargo clippy  *-p config --features dev --all-targets' "$log" || die "lint_also did not name what it ran"
says 'check  *-p config --features dev' just msrv || { cat "$log"; die "msrv ignores lint_also"; }
says 'cargo doc  *-p config --features dev' just doc || { cat "$log"; die "doc ignores lint_also"; }
reset "$init"
echo "ok: msrv rejects newer APIs and builds with the project's lint_features"

echo "== 15 a project recipe replaces the starter's; setup refuses core.hooksPath"
printf '\ntest:\n    echo project-test\n' >> justfile
[[ $(just test 2>/dev/null) == project-test ]] || die "a justfile recipe did not replace the starter's"
reset "$init"
git config core.hooksPath .githooks
rejects "core.hooksPath is set" just setup
mkdir .githooks
printf "#!/bin/sh\nexec .config/scripts/commit-msg.sh \"\$1\"\n" > .githooks/commit-msg
printf '#!/bin/sh\nexec .config/scripts/gitleaks-staged.sh\n' > .githooks/pre-commit
printf '# ours, unused\n' > lefthook.yml
says "nothing to install" just setup || { cat "$log"; die "setup refused core.hooksPath hooks that call the starter's scripts"; }
git config --unset core.hooksPath
just wiring || die "wiring refused .githooks/ that call the starter's scripts"
rm .githooks/pre-commit
rejects "lefthook.yml must extend" just wiring
reset "$init"
echo "ok: core.hooksPath (or .githooks/) hooks that call the starter's scripts satisfy setup and wiring"

echo "== 16 tests: nextest, and doctests"
fn_bad $'/// ```\n/// assert_eq!(config::LogFormat::parse("json"), None);\n/// ```\npub const DOC: u8 = 0;' crates/config/src/lib.rs
rejects "FAILED" just test
rejects "FAILED" just cover HEAD
sed -i 's/parse("json"), None/parse("nope"), None/' crates/config/src/lib.rs
says '1 passed' just cover HEAD || { cat "$log"; die "just cover did not run a good doctest"; }
reset "$init"
printf 'test_features := "--features only-these"\n' >> justfile
for r in test cover mutants; do
  says 'workspace --features only-these' just -n "$r" || { cat "$log"; die "test_features in justfile did not reach $r"; }
done
says 'nextest.*--no-fail-fast' just -n cover || { cat "$log"; die "cover stops at the first failure"; }
reset "$init"
echo "ok: test_features in justfile replaces --all-features in test, cover and mutants; cover runs every test"

echo "== 16a a test that hangs is stopped"
fn_bad $'#[cfg(test)]\nmod hang {\n    #[test]\n    fn hangs() {\n        std::thread::sleep(std::time::Duration::from_secs(60));\n    }\n}' crates/config/src/lib.rs
sed -i 's/period = "60s", terminate-after = 5/period = "1s", terminate-after = 2/' .config/nextest.toml
rejects "TIMEOUT.*hangs" just test; reset "$init"

echo "== 17 coverage floor on changed lines"
git update-ref refs/remotes/origin/main HEAD
fn_bad $'/// Doubles.\n#[must_use]\npub const fn double(x: u32) -> u32 {\n    x * 2\n}' crates/config/src/lib.rs
rejects "Missing lines" just cover
fn_bad $'#[cfg(test)]\nmod double_tests {\n    #[test]\n    fn doubles() {\n        assert_eq!(super::double(2), 4);\n    }\n}' crates/config/src/lib.rs
just cover >/dev/null
echo "ok: the tested change passes"
git update-ref -d refs/remotes/origin/main; reset "$init"

echo "== 18 fuzzing"
just fuzz 5 >/dev/null 2>&1 || die "clean fuzz run failed"
sed -i 's/^    pub fn parse(value: &str) -> Option<Self> {/&\n        let _ = value.as_bytes()[1];/' crates/config/src/lib.rs
rejects "panicked at" just fuzz 30; reset "$init"

echo "== 19 mutation testing"
just mutants >"$log" 2>&1 || { cat "$log"; die "mutants found survivors in the clean project"; }
fn_bad $'/// Doubles.\n#[must_use]\npub const fn double(x: u32) -> u32 {\n    x * 2\n}\n#[cfg(test)]\nmod weak {\n    #[test]\n    fn positive() {\n        assert!(super::double(2) > 0);\n    }\n}' crates/config/src/lib.rs
rejects "MISSED" just mutants --re double; reset "$init"

echo "all gates proven"
