# Template-owned (copier update overwrites it). Your recipes go in justfile, where a recipe
# with the same name replaces the one here.
export CARGO_BUILD_WARNINGS := "deny"
# The Varlock release `just varlock-run` (and so `just run`) expects (https://varlock.dev). Plain env vars need no Varlock.
varlock_version := "1.26.0"
diff_cover := "diff-cover==12.0.0"
# Features for `test`, `cover` and `mutants`. A project whose test features need a service
# (a database, a sandbox) sets its own after `set allow-duplicate-variables` in justfile:
# test_features := "--features fast-tests"
test_features := "--all-features"
# The feature flags `lint`, `doc`, `lint-changed`, `debt` and `msrv` build with. A project whose
# features cannot all be on at once (two that exclude each other) sets its own, like `test_features`.
lint_features := "--all-features"
# More feature sets for `lint`, `doc` and `msrv`, `;` between them, each with its own packages: when
# no single build covers all the code, e.g. "-p sdk --features dev; -p sdk --features staging".
lint_also := ""
# What the Claude Code hook lints with. It checks single crates (`-p`), where naming another
# crate's feature is an error: a project whose lint_features does that sets this to "".
lint_changed_features := lint_features

default: check

# Install the git hooks. lefthook will not install while core.hooksPath is set; hooks there
# that call the starter's scripts are accepted instead (see `just wiring`).
setup:
    #!/usr/bin/env bash
    set -euo pipefail
    if p=$(git config core.hooksPath); then
      if .config/scripts/wiring-check.sh --hooks-path; then
        echo "core.hooksPath is '$p' and its hooks call the starter's scripts: nothing to install."
        .config/scripts/tools-check.sh
        exit 0
      fi
      echo "core.hooksPath is set to '$p', so lefthook cannot install its hooks." >&2
      echo "It is shared by every worktree of this repo. Move any hooks you need into lefthook.yml" >&2
      echo "or lefthook-local.yml, then run: git config --unset core.hooksPath && just setup" >&2
      exit 1
    fi
    .config/scripts/tools-check.sh
    lefthook install

# Where CI runs (RUNNER_HEAVY, RUNNER_LIGHT), the git hooks, and whether anything blocks a red merge.
# Prints what it will change and asks first. See .config/scripts/setup-repo.sh for the options.
[positional-arguments]
setup-repo *args:
    @.config/scripts/setup-repo.sh "$@"

# Every gate runs, even after one fails; the failed ones are listed at the end. SKIP_GATES
# (comma-separated, e.g. `lint,test`) skips gates the project's own CI already runs.
check:
    #!/usr/bin/env bash
    set -uo pipefail
    failed=()
    for gate in wiring lints-check workflows modules log-fields fmt-check lint test doc deny unused dup typos env-check docker-check; do
      if [[ ,${SKIP_GATES:-}, == *",$gate,"* ]]; then echo "== just $gate: skipped (SKIP_GATES)" >&2; continue; fi
      echo "== just $gate" >&2
      just "$gate" || failed+=("$gate")
    done
    if ((${#failed[@]})); then echo "check: failed gates: ${failed[*]}" >&2; exit 1; fi

# Project-owned files still wired to the starter (justfile import, rules link, .gitignore).
wiring:
    .config/scripts/wiring-check.sh

# The project's own GitHub workflows are valid, and their actions pinned to a commit SHA.
workflows:
    .config/scripts/workflows-check.sh

# Every library crate has a row in docs/shared-modules.md.
modules:
    .config/scripts/modules-check.sh

# No log field named like a secret.
log-fields:
    .config/scripts/log-fields-check.sh

# Rewrite the Cargo.toml lint block from .config/lints.toml and lints.toml.
lints:
    .config/scripts/lints.sh

lints-check:
    .config/scripts/lints.sh --check

# Adopt the strict lints in an existing project (see the starter README).
debt:
    .config/scripts/debt.sh

fmt-check:
    cargo fmt --all --check

lint: (_also "cargo clippy SET --all-targets --locked -- -D warnings")
    cargo clippy --workspace --all-targets {{lint_features}} --locked -- -D warnings
    cargo clippy --workspace --all-targets --locked -- -D warnings

# CMD once for each feature set in `lint_also`, in place of the word SET.
_also cmd:
    #!/usr/bin/env bash
    set -euo pipefail
    IFS=';' read -ra sets <<<{{quote(lint_also)}}
    for set in "${sets[@]}"; do
      [[ $set =~ [^[:space:]] ]] || continue
      cmd={{quote(cmd)}}; cmd=${cmd/SET/$set}
      echo "$cmd" >&2
      eval "$cmd"
    done

# Clippy on the crates changed since the merge base with origin/main (the Claude Code Stop hook runs it).
lint-changed *args:
    .config/scripts/lint-changed.sh {{args}}

# One build for the whole workspace, so features unify as in `cargo build --workspace`. If your
# CI tests crate by crate, replace this recipe in justfile (`cargo nextest run -p ...`).
# nextest runs no doctests, so `cargo test --doc` runs them.
test:
    cargo nextest run --workspace {{test_features}} --locked --no-tests=warn --no-fail-fast
    cargo test --doc --workspace {{test_features}} --locked

doc: (_also 'RUSTDOCFLAGS="-D warnings" cargo doc SET --no-deps --locked')
    RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps {{lint_features}} --locked

# Licenses, advisories, sources, and crate boundaries (bans with wrappers).
# A table in deny.toml replaces the same table in .config/deny.toml. `just deny advisories` runs one
# of the checks (the daily CI job).
deny *checks:
    mkdir -p target
    awk 'FILENAME == ARGV[1] { if (/^\[/) own[$0] = 1; next } /^\[/ { skip = ($0 in own); if (skip) print "deny: deny.toml replaces " $0 " from .config/deny.toml" > "/dev/stderr" } !skip' deny.toml .config/deny.toml > target/deny.toml
    cat deny.toml >> target/deny.toml
    cargo deny --config target/deny.toml check {{checks}}

# Unused dependencies. Unused code fails `lint` (dead_code, unreachable_pub).
unused:
    cargo shear

# Copy-paste detector: a copy that origin/main does not have fails (any copy, without origin/main).
# Prints the clone list only on failure.
dup:
    #!/usr/bin/env bash
    set -euo pipefail
    mode=(--exit-code)
    if git rev-parse -q --verify origin/main >/dev/null; then mode=(--baseline-from-ref origin/main --fail-on-new-clones); fi
    if ! out=$(npx --yes jscpd@5.4.4 --config .config/jscpd.json . "${mode[@]}" 2>&1); then echo "$out"; exit 1; fi
    grep -E 'Found [0-9]+ clones|Total:' <<<"$out" | tail -n 2 || true

typos:
    typos

# .env.schema documents variables; a @sensitive item never carries a value there.
env-check:
    .config/scripts/env-check.sh

# The container files agree on env names: compose.yaml and .env.example, and every variable set
# for the container is one the config crate reads. Passes when there is no compose.yaml.
docker-check:
    .config/scripts/docker-check.sh

# Lint the Dockerfile (settings in .hadolint.yaml).
hadolint:
    hadolint Dockerfile

secrets:
    gitleaks git --redact --no-banner

# Build with exactly the declared minimum Rust version.
msrv:
    #!/usr/bin/env bash
    set -euo pipefail
    v=$(sed -nE 's/^rust-version = "([^"]+)".*/\1/p' Cargo.toml)
    [[ -n $v ]] || { echo 'set rust-version in [workspace.package] of Cargo.toml' >&2; exit 1; }
    rustup toolchain install --profile minimal --no-self-update "$v"
    cargo "+$v" check --workspace --all-targets {{lint_features}} --locked
    just _also "cargo +$v check SET --all-targets --locked"

commits base head:
    .config/scripts/commit-msg.sh --range {{base}} {{head}}

# Every test (doctests too) in one instrumented build, then the coverage floor on the lines changed
# since BASE (diff-cover over cargo-llvm-cov's LCOV). CI runs the tests here and nowhere else.
# The floor is a percentage of changed, instrumented lines; unchanged code is not counted, and
# neither are doctests. --no-fail-fast: one failure must not hide the others.
cover base="origin/main" floor="80":
    cargo llvm-cov nextest --workspace {{test_features}} --locked --no-tests=warn --no-fail-fast --lcov --output-path target/lcov.info
    just cover-doc '{{test_features}}'
    uvx '{{diff_cover}}' target/lcov.info --compare-branch='{{base}}' --fail-under='{{floor}}'

# The doctests against the build `cover` just made, so nothing compiles twice. They run, and fail,
# as in `just test`; their coverage is not reported (stable Rust cannot).
cover-doc features=test_features:
    #!/usr/bin/env bash
    set -euo pipefail
    dir=${CARGO_TARGET_DIR:-target}/llvm-cov-target
    env=$(cargo llvm-cov show-env --sh 2>/dev/null)
    eval "$env"
    CARGO_TARGET_DIR=$dir LLVM_PROFILE_FILE=/dev/null RUSTDOCFLAGS="${RUSTDOCFLAGS:-} -C instrument-coverage" \
      cargo test --doc --workspace {{features}} --locked

# Run every fuzz target for SECONDS each (nightly toolchain, cargo-fuzz). A crash fails.
fuzz seconds="60":
    #!/usr/bin/env bash
    set -euo pipefail
    [[ -f fuzz/Cargo.toml ]] || { echo "fuzz: no fuzz/ directory, nothing to run" >&2; exit 0; }
    host=$(rustc -vV | sed -n 's/^host: //p') # cargo-fuzz otherwise builds for its own build target
    for target in $(cargo +nightly fuzz list); do
      cargo +nightly fuzz run --target "$host" "$target" -- -max_total_time={{seconds}}
    done

# Mutation testing: a mutant the tests do not catch (MISSED) fails. Extra args go to cargo
# mutants (e.g. `--re NAME`, `--in-diff FILE`, `--shard 1/4`).
mutants *args:
    cargo mutants --workspace {{test_features}} --test-tool nextest --no-shuffle {{args}}

# Mutants only in the code changed since BASE (fast; for a pull request).
mutants-diff base="origin/main":
    mkdir -p target
    git diff '{{base}}'... > target/mutants.diff
    cargo mutants --workspace {{test_features}} --test-tool nextest --in-diff target/mutants.diff

# Run the app with values from .env.schema and your own .env.local (docs/starter/secrets.md).
# `cargo run` with plain environment variables works the same without Varlock.
[positional-arguments]
run *args:
    @{{quote(just_executable())}} --justfile {{quote(justfile())}} varlock-run '' cargo run "$@"

# Run CMD with values from Varlock, for project recipes. FILTER picks which variables it gets
# (`varlock run --filter`, e.g. a '#tag'); '' passes all of them. Each argument reaches CMD as
# one word, never re-read by a shell.
[positional-arguments]
varlock-run filter +cmd:
    #!/usr/bin/env bash
    set -euo pipefail
    have=$(varlock --version 2>/dev/null || true)
    [[ $have == '{{varlock_version}}' ]] || { echo "varlock {{varlock_version}} wanted, found '${have:-none}': npm install -g varlock@{{varlock_version}}" >&2; exit 1; }
    filter=$1; shift
    VARLOCK_TELEMETRY_DISABLED=true varlock run ${filter:+"--filter=$filter"} --inject vars -- "$@"

# CPU profile with samply (docs/starter/profiling.md).
profile *args:
    cargo build --profile profiling
    samply record target/profiling/app {{args}}

# Heap profile with dhat: writes dhat-heap.json (docs/starter/profiling.md).
profile-heap *args:
    cargo run --profile profiling --features app/dhat-heap -- {{args}}
