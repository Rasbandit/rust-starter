# Changelog

## Unreleased
### Container files
- `just docker-check` also fails when the Dockerfile's Rust image is not the version in `rust-toolchain.toml`, or the builder and the runtime are different Debian releases. **Upgrade:** it checks your own `Dockerfile` after `copier update`; put both versions in one pull request.
- New projects: Rust 1.100.1, and cargo-chef comes as its release binary, checked by hash, instead of being compiled in every build without a cache. To take it, copy the `chef` stage from the template's `Dockerfile`.
- New projects: `.dockerignore` also refuses a `.env` inside `crates/` and `.cargo/credentials*`. To take it, copy those two lines.
### Fixes from the template audit
- Seven new lints, errors in every project: `let_underscore_must_use`, `unused_result_ok`, `map_err_ignore`, `string_slice`, `unreachable`, `print_stdout`, `print_stderr`. **Expect hits after `copier update`:** run `just debt`, then pay them off. Add `allow-print-in-tests = true` to your `clippy.toml`.
- `crates/invariant` (new projects; in an older one copy the folder from `template/` and add its row to `docs/shared-modules.md`): `must`, `item`, `item_mut` and `fit` stop the program when a value only a bug could make missing is missing. The rules say when to use it, when to return an error and when to handle the `None`.
- `clippy.multiple_crate_versions` is off: `just deny` already reports duplicates as a warning, and most dependency trees have one.
- `rust-starter-advisories.yml`: a daily check of `Cargo.lock` against new security advisories, on the light runner. `copier update` adds it. A project with a private git dependency sets the repository variable `PRIVATE_GIT_URL` and the secret `PRIVATE_GIT_KEY`, or the job cannot read the dependency tree; `rust-starter.yml` now reads the same two.
- **A private repo with no `RUNNER_HEAVY` or `RUNNER_LIGHT` now fails before any machine starts,** with a message that names the variable, instead of using paid minutes. To pay on purpose, set the variable to `"ubuntu-latest"`, quotes included.
- The nightly keeps the inputs fuzzing found, uses tools the runner already has, and can fetch a private git dependency (same variable and secret). `mutants` never uses `sr-target`, which could leave a mutated build behind.
- Docker jobs that run at once on one machine no longer share an image, a compose project or a builder, and remove what they made.
- New gates in `just check`: `workflows` (actionlint, and every action in your own workflows pinned to a commit SHA), `modules` (each library crate has a row in `docs/shared-modules.md`) and `log-fields` (no log field named like a secret). **Expect hits after `copier update`.**
- `rust-toolchain.toml` pins a release and Dependabot moves it. Yours is project-owned: pin it too, and add the `rust-toolchain` entry to your `.github/dependabot.yml`.
- `.config/nextest.toml` (project-owned, written when missing): a hanging test is stopped after 5 minutes. `.editorconfig` too.
- `lint_also` in `justfile`: more feature sets for `lint`, `doc` and `msrv`, for features that exclude each other. `lint_changed_features`: what the Claude Code hook lints with.
- New CI job `guards`: fails when a template-owned file differs from the starter, your own recipe replaces a gate, `justfile` sets `SKIP_GATES` or changes how every gate runs (e.g. `set shell`), a new `allow` or advisory ignore has no reason, or a debt count rose. Exceptions go in the new project-owned `guards.toml`, with a reason. **Upgrade:** list `.github/workflows/rust-starter.yml` there if you pass your own inputs, each gate you replace (e.g. `test`, `cover`) and a `set shell` in your `justfile`. Add the `ignore` entry for the starter to your `.github/dependabot.yml`, or its weekly pull request moves the workflow pin and fails. Require `rust / guards` if you require checks.
- `just setup-repo`: sets `RUNNER_HEAVY` and `RUNNER_LIGHT`, installs the hooks, says whether anything blocks a red merge. It prints the change and asks first. `just setup` lists missing tools.
- `require-checks.sh` says when GitHub offers no merge protection (a private repo on a free plan) instead of "already has a ruleset". `--status` only reports.
- The lint hook works on a crate that shares its name with a dependency: it stopped with "specification is ambiguous" and linted nothing.
- The lint hook also runs on SubagentStop. **Upgrade:** `.claude/settings.json` is yours, so copy the entry from the template.
- Rules: work is done when CI is green on the last commit, not after a local run. New `docs/starter/ci.md`; new skill `test-database`.
- `guards` lets a listed `rust-starter.yml` add jobs that call the project's own workflows. Its one call of the starter must stay in the same job, at the same commit, and still run.
### Faster CI and hooks
- The tests run once per pull request. The new `test` job (it replaces `coverage`) runs `just cover`: nextest and the doctests in one instrumented build, then the coverage floor. `check` runs every other gate and builds no tests. `test` also runs on main.
- `just cover` now runs the doctests too (`just cover-doc`), against the build it just made.
- No job waits for another. The `scope` job is gone: each job decides in its first step whether the change can affect it. A failed or empty diff, or a `docs-only` that is empty, not a valid regex or ends in a newline, now builds everything (it used to skip), and code moved to `docs/` counts as a code change.
- New `runs-on-heavy` and `runs-on-light` inputs, from the repository variables `RUNNER_HEAVY` and `RUNNER_LIGHT` (labels as JSON). Unset means `ubuntu-latest`; fork pull requests always run there. Self-hosted runners skip GitHub's cache, install only missing tools, and keep `target/` through the machine's own `sr-target` command (README).
- Dependencies are cached with `actions/cache`, saved from main only and only for a new key (rustc version, `Cargo.toml`, `Cargo.lock`, repo visibility), after `.config/scripts/cache-strip-private.sh`:
  - Public repo: crates.io crates only. A compiled crate stays only if its own dep-info names the source of a crates.io package in `Cargo.lock`, so a private crate whose `[lib]` name matches a crates.io one goes too. It fails the job, so nothing is saved, if a file still names a git checkout or another registry's sources. A public repo with a private git dependency used to save no cache.
  - Private repo: its git dependencies are kept as well.
  - A crates.io crate that shares its name with a workspace crate (e.g. `log`) stays cached.
  - On a public repo it also removes other registries' crate files from `~/.cargo/registry`.
  - Outside CI it refuses to run unless `CARGO_HOME` is set.
  - A new Rust release starts from an empty cache: nothing the old compiler built is reused, and it would stay in the cache for good.
- CI builds use `CARGO_INCREMENTAL=0` and `CARGO_PROFILE_DEV_DEBUG=line-tables-only`.
- Git hooks compile nothing. Pre-commit runs rustfmt, typos and gitleaks on the staged files, in parallel; pre-push runs rustfmt and typos on the whole tree, lints drift and the pushed commits' subjects. Clippy moved out of pre-push; the Claude Code Stop hook and CI keep it.
- `just wiring` fails outside CI when the git hooks are not installed, and says the command to run.
- `check.sh` fails if a tracked file names a LAN address or a `LAN_*` variable.
- `copier update` now updates `.config/lefthook.yml`, `.config/lints.toml` and `.config/deny.toml`: the rule that protects your own files of those names also matched them, so they kept the version of the first copy. **Expect new lints from this update.**
- **Upgrade:**
  - Required checks: `rust / scope` and `rust / coverage` no longer exist. Require `rust / test` instead, or pull requests wait forever.
  - `.claude/settings.json` is yours: add `.config/scripts/wiring-check.sh --hooks-installed` to its SessionStart hook (see the template) to be told when the git hooks are missing.
  - A project with its own `cover` recipe: run your doctests in it (`just cover-doc '<features>'`), since CI runs no others.
  - The old `v0-rust-starter*` cache entries are no longer read and expire after a week.
  - Your own workflows that use `Swatinem/rust-cache` with a private git dependency on a public repo still save `~/.cargo/git`. Restore, strip, then save, as `rust-ci.yml` does.
- `just varlock-run FILTER CMD`: the Varlock version check and run command, for project recipes; `just run` uses it.
### Required checks, optional nightly, review follow-ups
- `.config/scripts/require-checks.sh OWNER/REPO`: a ruleset that requires every `rust-starter.yml` job on a new repo (`--dry-run` prints it). It refuses a repo older than a week or one with a ruleset or branch protection.
- `nightly` question (on for a new project, off when adopting) for `rust-starter-nightly.yml`. `copier update` never adds or deletes it: it refreshes a copy the project has.
- `just lints`: spaced headers (`[ workspace.lints.clippy ]`) and empty lint tables no longer leave a duplicate table; comments in a moved table move with it.
- Commit check: a revert of a revert (`Revert "Revert "...""`, `Reapply "..."`) passes.
- `just docker-check`: a ` #` inside a quoted YAML value no longer hides the variables after it.
- `lint_features` (default `--all-features`): `just lint`, `just doc`, `just debt`, `just msrv` and the Stop hook script (`lint-changed.sh`) use it, so a project whose features exclude each other sets its own.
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
