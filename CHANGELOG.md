# Changelog

## Unreleased
### Faster CI
- The starter stays network-neutral: `check.sh` fails if any tracked file other than docs names a LAN address or a `LAN_*` variable. A project's CI profile (runners, mirrors, caches) lives in the project and reaches the shared workflows only as inputs.
- Rust jobs cache crates.io crates only, through `runs-on/cache`. It behaves like actions/cache and stores in the runner's S3 bucket (`RUNS_ON_S3_BUCKET_CACHE`) when one is set.
  - Before each save from main, `.config/scripts/cache-strip-private.sh` keeps only crates.io crates (a keep-list, so a renamed `[lib]` of a git dependency is removed too) and removes profile outputs, coverage data and `~/.cargo/git`.
  - Cache keys include the rustc version and `Cargo.toml`, so a new stable release or an MSRV bump saves a fresh cache.
  - It handles both cargo build-dir layouts (the newer `build/<pkg>/<hash>/` one has no `.fingerprint/`) and removes anything in `target/` that is not a profile.
  - If any file still names a git checkout, or a file cannot be read, it fails the job, so nothing is saved.
  - With no `target/` (every build gate skipped) it passes: there is no build output to leak.
  - Runners whose S3 cache key is read-only: new inputs `cache-environment` and `cache-s3-key-id`. On main, check, msrv and coverage use that environment, and only the save step gets its `CACHE_S3_SECRET`. `rust-starter.yml` passes the repository variables `CACHE_WRITER_ENVIRONMENT` and `CACHE_S3_KEY_ID`; unset changes nothing.
  - Outside CI (`CI` not `true`) it refuses to run unless `CARGO_HOME` is set, so a run by hand does not delete the developer's `~/.cargo/git`.
  - A public repo with a private git dependency now gets a cache too; until now it saved none.
- Coverage also runs on main, against `HEAD` (no changed lines), so its instrumented build is cached for pull requests.
- CI builds use `CARGO_INCREMENTAL=0` and `CARGO_PROFILE_DEV_DEBUG=line-tables-only`. Panics and backtraces keep file and line, and the build and cache get smaller.
- New `runs-on-heavy` and `runs-on-light` inputs (runner labels as JSON). Heavy: check, msrv, coverage, docker; light: scope, commits, secrets. `rust-starter.yml` passes the repository variables `RUNNER_LABELS_HEAVY` and `RUNNER_LABELS_LIGHT`. Pull requests whose code is not from the repo always run on `ubuntu-latest`. `rust-nightly.yml` takes `runs-on-heavy` for fuzz and mutants, and `rust-starter-nightly.yml` passes `RUNNER_LABELS_HEAVY`. `check.sh` fails if a reusable job has no class.
- **Upgrade:**
  - `copier update` adds `.config/scripts/cache-strip-private.sh` and the two `runs-on-*` lines, and deletes no project file.
  - The old `v0-rust-starter*` rust-cache entries are no longer read. They expire after a week unused.
  - Your own workflows that use `Swatinem/rust-cache` with a private git dependency on a public repo still save `~/.cargo/git`. Switch them to restore, then strip, then save, as `rust-ci.yml` does.
- `just varlock-run FILTER CMD`: the Varlock version check and run command, for project recipes; `just run` uses it.
### Required checks, optional nightly, review follow-ups
- `.config/scripts/require-checks.sh OWNER/REPO`: a ruleset that requires every `rust-starter.yml` job on a new repo (`--dry-run` prints it). It refuses a repo older than a week or one with a ruleset or branch protection.
- `nightly` question (on for a new project, off when adopting) for `rust-starter-nightly.yml`. `copier update` never adds or deletes it: it refreshes a copy the project has.
- `just lints`: spaced headers (`[ workspace.lints.clippy ]`) and empty lint tables no longer leave a duplicate table; comments in a moved table move with it.
- Commit check: a revert of a revert (`Revert "Revert "...""`, `Reapply "..."`) passes.
- `just docker-check`: a ` #` inside a quoted YAML value no longer hides the variables after it.
- `lint_features` (default `--all-features`): `just lint`, `just doc`, `just debt` and the pre-push and Stop hook script (`lint-changed.sh`) use it, so a project whose features exclude each other sets its own.
- README: a typos baseline uses `extend-identifiers` or `extend-ignore-re`, not `extend-words`.

### Optional container files
- `docker` question (default off) adds:
  - a `Dockerfile` (cargo-chef layers, distroless `cc-debian13` as uid 65532, base images pinned by digest, Dependabot `docker` entry);
  - an allowlist `.dockerignore`;
  - `compose.yaml` (init, read-only, no capabilities, secret file);
  - `.env.example`, `.hadolint.yaml` and `docs/starter/docker.md`.
- `just docker-check` (in `just check`, passes without `compose.yaml`) checks:
  - that `compose.yaml` and `.env.example` agree;
  - that every variable set for the container is in `config::VARS`;
  - that `.env` and `secrets/` are ignored.
- `just hadolint`.
- Reusable CI `docker` input: hadolint, the env check, an image build, a `docker compose run` with a real secret file, and a Grype scan (high or critical with a fix fails).
- `.gitignore` ignores `.env` and `/secrets/`.
- The project-owned container files are written by a copy only: `copier update` never deletes them, even with `-d docker=false`. To add them later: `copier copy --overwrite -d docker=true`.

### Update safety and adoption (from a second project update)
- `copier update` no longer deletes a path an older release wrote and this one dropped (`.github/workflows/ci.yml`, `scripts/*.sh`): it deleted a project's own `ci.yml`. They are listed in `_exclude`, and `just wiring` lists the ones that are still unchanged old copies; `check.sh` fails when a template path disappears without that.
- Adopting writes no `.env.schema` or `.cargo/mutants.toml`, and `docs/starter/rules.md` leaves out the sample-crate rules.
- `test_features` (default `--all-features`) for `test`, `cover` and `mutants`, overridable in `justfile` (`set allow-duplicate-variables`).
- Git hooks in `core.hooksPath` (default `.githooks/`) that call the starter's scripts satisfy `just wiring` and `just setup`.
- `just cover` runs every test after a failure (`--no-fail-fast`).
- Reusable CI: `skip-gates` input (repository variable `RUST_STARTER_SKIP_GATES`) skips gates a project's own CI runs, including the msrv and coverage jobs; the msrv job caches its build.
- README: change answers with `copier update -d`, `llvm-tools` in an adopted toolchain, rlimited tests under coverage, the `.githooks` pattern.

### Adoption fixes (from applying the starter to an existing 20-crate workspace)
- Project-owned now, so `copier update` and `copier copy --overwrite` keep them: `AGENTS.md`, `CLAUDE.md`, `justfile`, `.gitignore`, `rust-toolchain.toml`, `rustfmt.toml`, `.github/dependabot.yml`, `.claude/settings.json`, `.env.schema`, `fuzz/`, `.cargo/mutants.toml`.
- Starter rules moved to template-owned `docs/starter/rules.md`, linked from `AGENTS.md`; recipes moved to `.config/starter.just`, imported by the `justfile`, where a same-named recipe (e.g. `test`) replaces the starter's.
- `just wiring` (and a CI step before `just check`) fails when the `justfile` no longer imports the starter recipes, `AGENTS.md` does not link the rules, or `.env.local` is not ignored.
- `adopt` question: skips the sample crates, `fuzz/` and `docs/brief.md`; `claude_plugin` question (default off when adopting).
- The workflow is now `rust-starter.yml` (name `rust-starter`), so a project's `ci.yml` is its own; the concurrency group carries the workflow name and no longer cancels project jobs.
- Reusable CI: docs-only pull requests skip the Rust jobs; the Rust cache has its own prefix key.
- `just msrv` reads `rust-version` with a trailing comment.
- `just check` runs every gate and lists the failed ones.
- `just setup` stops with the unset command when `core.hooksPath` is set.
- Pre-push lints only the changed crates (the workspace when a shared file changed); the Stop hook no longer lints the whole workspace on a shared change, it says to run `just lint`. The pre-commit secret scan warns and passes when gitleaks is missing.
- Debt mode: also rustdoc lints and the no-feature pass; warns before allowing a threshold lint; prints a `deny.toml` block for failing advisories; passes the lint cap to clippy-driver only, so `just lint` rebuilds no dependency afterwards.
- `just deny` says which template tables `deny.toml` replaces; `just dup` lists clones only on failure.
- README: adoption steps, which files are kept, `core.hooksPath`, excluded crates, clippy.toml keys to merge, typos has no baseline, workspace vs per-crate tests, upgrading.

- Review fixes: a stub `project.just` stays in the template, so `copier update` no longer deletes a project's `project.just`; `lefthook.yml` is project-owned and extends template-owned `.config/lefthook.yml`; the scripts moved to `.config/scripts/` and the nextest CI profile was dropped, so adopting overwrites nothing a project already has there; docs-only pull requests still run `wiring` and `typos`; `env-check` reads decorators after a value; pre-push lints a root package's `src/` and lints the workspace without `origin/main`; `fuzz/Cargo.lock` is committed; `Telemetry` debug output hides an endpoint password.

### Added
- Errors: one convention (`thiserror` per library crate, `anyhow` only in binaries), enforced by a `deny.toml` wrapper.
- `crates/telemetry`: one call sets up `tracing` (readable in dev, JSON in release), `metrics` with a Prometheus endpoint, and OpenTelemetry OTLP/HTTP export behind the `otel` feature, off by default. Profiling docs and recipes for samply, dhat and tokio-console; a `profiling` profile.
- Coverage floor (80%) on changed lines: `just cover` (cargo-llvm-cov + diff-cover), a CI job on pull requests.
- Fuzzing: `fuzz/` with a cargo-fuzz target, `just fuzz`, nightly workflow.
- Mutation testing: `just mutants` (cargo-mutants), nightly workflow, `just mutants-diff` for a branch.
- Tests run on cargo-nextest (`--no-fail-fast`), doctests with `cargo test --doc`.
- Release profile: thin LTO, one codegen unit, debuginfo stripped.
- Secrets: `crates/config` reads `NAME` or a mounted `NAME_FILE`, secrets as `secrecy::SecretString`; `.env.schema` for Varlock (pinned 1.26.0, `just run`) with each person's values in a git-ignored `.env.local`; plain environment variables need no Varlock; `just env-check` rejects a secret value in the schema; `docs/starter/secrets.md`.

### Earlier
- Copy-paste detector (jscpd): fails on copies `origin/main` lacks, or any copy without it.
- Unused dependency check (cargo-shear); unused code stays a lint error.
- Skills as a Claude Code plugin (`rust-kit`): `new-module`, `promote-pattern`, `project-kickoff`.
- Crate boundaries: `deny.toml` wrappers say which crate may use a library.
- Secret scanning (gitleaks) on commit and in CI.
- Dependabot: weekly, grouped, 3-day cooldown.
- Commit subject check in CI (and the hook), at most 50 chars.
- Template-owned rules in `.config/`, project-owned in `lints.toml`, `clippy.toml`, `deny.toml`; `just lints` merges lints into `Cargo.toml`.
- Reusable CI (`rust-ci.yml`, `workflow_call`) that generated projects call; the starter tests it on a rendered project.
- Stop hook lints only the crates changed since the merge base with `origin/main`, from the hook's cwd, with a timeout.
- Debt mode (`just debt`): adopt the strict lints in an existing project, failing lints listed as allow with counts.
- MSRV job: builds with exactly `rust-version`.
- Agent rules research; borrowed rules on tests, bool parameters, re-exports and duplication.
- `check.sh` proves every gate rejects a bad example for the right reason.
- Review fixes: `just lints-check` requires `[lints] workspace = true` in every crate; `just lints` refuses to drop content after its block and keeps blank lines; it moves old `[workspace.lints]` tables into `lints.toml`; a `deny.toml` table replaces the template's; `copier update` from 0.1.0 is tested.
- Dependabot subjects `build(deps): bump ...` pass the commit check; merge-like subjects no longer bypass it in CI.
- Third-party actions pinned to SHAs, downloads checksummed; projects call the shared workflow at the starter commit they were rendered from.
- `just lints` reads lint table headers with comments and refuses, writing nothing, on lines it cannot move; copier 9.15.0 or newer is required (the shared workflow pin); `Revert "<valid subject>"` passes; only dependabot[bot] may exceed 50 chars.
- jscpd scans the whole repo, not only `crates/`; two more hook bypasses denied.

## 0.1.0
- First version: strict lints, CI, git hooks, agent rules and hooks, shared-module table.
