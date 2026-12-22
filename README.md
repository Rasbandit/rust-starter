# rust-starter

A copier template for strict Rust workspaces where AI agents reuse shared modules instead of copying code.

New project: `uvx copier copy gh:Rasbandit/rust-starter <new-dir>`, then `git init && just setup`, then `just setup-repo` once the GitHub repo exists, then run the `project-kickoff` skill in Claude Code.
Update a project: `uvx copier update` inside it, then `just wiring && just lints && just check`. Change an answer with `-d`, e.g. `uvx copier update -d adopt=true -d claude_plugin=false`, not by editing `.copier-answers.yml` (copier rewrites it in its own order). See "Upgrading" below for projects made before the justfile split.
Required checks on a new GitHub repo: after the first CI run, `.config/scripts/require-checks.sh OWNER/REPO` adds a ruleset that requires every `rust-starter.yml` job (`--dry-run` prints it). It refuses a repo older than a week or one that already has a ruleset or branch protection: set those by hand. GitHub offers neither for a private repo on a free plan; there nothing blocks a red merge, and the script says so.
Claude Code skills (`new-module`, `test-database`, `promote-pattern`, `project-kickoff`): new projects enable them (the `claude_plugin` question); elsewhere run
`/plugin install rust-kit --marketplace Rasbandit/rust-starter`.

## Gates
`just check` runs the gates, even after one fails, and lists the failed ones. Coverage, secrets, commit subjects, minimum Rust and hadolint have their own recipes and run in CI; `./check.sh` here proves each gate rejects a bad example.

| Gate | Tool | Recipe |
|---|---|---|
| Strict lints, warnings as errors, shared-module bans | clippy (`.config/lints.toml`, `clippy.toml`) | `just lint` |
| Unused code / unused dependencies | rustc `dead_code`, `unreachable_pub` / cargo-shear | `just lint` / `just unused` |
| Copy-paste: a copy that `origin/main` lacks fails | jscpd | `just dup` |
| Crate boundaries: which crate may use a library | cargo-deny `wrappers` (`deny.toml`) | `just deny` |
| Errors: only binaries use `anyhow` | cargo-deny `wrappers` | `just deny` |
| Own workflows valid, their actions pinned to a commit SHA | actionlint, `.config/scripts/workflows-check.sh` | `just workflows` |
| Every library crate has a row in `docs/shared-modules.md` | `.config/scripts/modules-check.sh` | `just modules` |
| No log field named like a secret | `.config/scripts/log-fields-check.sh` | `just log-fields` |
| Tests, doctests | cargo-nextest, `cargo test --doc` | `just test` |
| Coverage floor (80%) on the lines a branch changes | cargo-llvm-cov + diff-cover | `just cover` (CI: pull requests) |
| No secret value in `.env.schema` | `.config/scripts/env-check.sh` | `just env-check` |
| Container env names in step: `compose.yaml` and `.env.example`, container variables and `config::VARS`; `.env` ignored (`docker=true`) | `.config/scripts/docker-check.sh` | `just docker-check` |
| Dockerfile lint (`docker=true`) | hadolint (`.hadolint.yaml`) | `just hadolint` (CI: docker job) |
| Project files wired to the starter (justfile import, rules link, git hooks, `.env.local` ignored, no stale starter copies) | `.config/scripts/wiring-check.sh` | `just wiring` |
| Secrets in commits | gitleaks, on commit and in CI | lefthook / `just secrets` |
| Commit subject: conventional, at most 50 chars | `.config/scripts/commit-msg.sh`, on commit and in CI | `just commits BASE HEAD` |
| Minimum Rust version (`rust-version`) builds | rustup + cargo | `just msrv` |
| A project did not loosen what checks it: template-owned files, replaced gates, unexplained allows and ignores, rising debt (`guards.toml` lists exceptions) | `.config/scripts/guards-check.py`, from a render of the starter | CI's `guards` job |
| New security advisories, daily | cargo-deny | `just deny advisories` (CI: `rust-starter-advisories.yml`) |
| Fuzzing: no input crashes a target | cargo-fuzz (nightly) | `just fuzz` (CI: nightly) |
| Mutation testing: tests catch every mutant | cargo-mutants | `just mutants` (CI: nightly) |

CI: each project's `.github/workflows/rust-starter.yml` calls `.github/workflows/rust-ci.yml` here, and `rust-starter-nightly.yml` calls `rust-nightly.yml` (fuzz, mutants; the `nightly` question, on for a new project, off when adopting), both pinned to the starter commit the project was rendered from. All jobs start at once; none waits for another:

| Job | What it runs |
|---|---|
| `check` | every gate of `just check` except the tests |
| `test` | `just cover`: every test and doctest once, in one instrumented build, then the coverage floor on changed lines. On main too (no changed lines there, so the tests alone) |
| `msrv` | a build with the declared minimum Rust |
| `commits`, `secrets` | commit subjects, gitleaks over the history |
| `guards` | renders the starter at the project's `_commit` and compares |
| `docker` | with `docker=true`: hadolint, env check, image build, a compose run, Grype scan |

- **Docs-only pull requests** (`*.md`, `docs/`, `LICENSE`; the `docs-only` regex) build no Rust: each job decides in its first step, so `test` and `msrv` end there and pass, and `check` runs only `wiring` and `typos`. A project adds trees no crate reads, e.g. `^web/`. A diff that fails or is empty builds everything, and so does a regex that is empty, invalid or matches an empty line (a YAML `|` block ends in a newline: use quotes).
- **Runners:** the repository variables `RUNNER_HEAVY` (check, test, msrv, docker, nightly) and `RUNNER_LIGHT` (commits, secrets, guards, advisories) hold runner labels as JSON, e.g. `["self-hosted","heavy"]`. `just setup-repo` sets them. Unset means `ubuntu-latest` on a public repo; on a private one, where minutes cost money, the run fails before any machine starts and names the variable (`"ubuntu-latest"`, quotes included, pays on purpose). Pull requests from forks always run on `ubuntu-latest`. On a self-hosted runner the jobs use the tools already installed (missing ones are downloaded), do not touch GitHub's cache (but for the nightly's small fuzz corpus), and check, test and msrv first run `sr-target` if the machine has that command: it must link `./target` to a directory that outlives the job and restore the modification times of unchanged files. Without it every job builds from nothing. Build releases on `ubuntu-latest` without a cache: any job on your machine can alter what a later one there writes to a cache.
- **Cache:** built dependencies, saved from main only, after `.config/scripts/cache-strip-private.sh`. A public repo's cache keeps crates.io crates only, since fork pull requests can restore it. A private repo's also keeps its git dependencies: delete those caches before you make the repo public (`gh cache delete --all`).
- **Inputs:** `docs-only`, `coverage-floor`, `skip-gates`, `docker`, `runs-on-heavy`, `runs-on-light`, and `private_git_url` with the secret `private_git_key`: one private GitHub dependency fetched over a read-only SSH deploy key, held in ssh-agent only, with github.com's host key pinned and only that URL rewritten to SSH. check, test and msrv get it; docker does not. The scheduled workflows read the same two from the variable `PRIVATE_GIT_URL` and the secret `PRIVATE_GIT_KEY`. Without the key (fork pull requests) those jobs fail at once.
- **Gates your own CI already runs:** set the repository variable `RUST_STARTER_SKIP_GATES` (e.g. `lint,msrv`). `cover` there runs the tests without instrumentation; `test,cover` skips the test job.
- The concurrency group includes the workflow name, so it never cancels the project's own workflows. Actions are pinned to commit SHAs; downloads are checksummed.

Git hooks (lefthook, installed by `just setup`) compile nothing, so they are fast in a fresh worktree too. Commit: rustfmt, typos and gitleaks on the staged files, and the subject. Push: rustfmt and typos on the whole tree, lints drift, and the subjects of the pushed commits. Clippy is not in a git hook: each worktree has its own cold `target/`, where it takes minutes. The Claude Code hook that runs when an agent or a subagent stops (Stop, SubagentStop) runs it on the crates changed since the merge base with `origin/main`, and CI on everything. `just wiring` fails outside CI, and a Claude Code session says so at its start, when the hooks are not installed.

Dependabot: weekly, grouped, 3-day cooldown, `build(deps):` subjects (exempt from the 50-char limit).

## What a new project gets
- `crates/config`: every setting from `NAME` or a mounted file `NAME_FILE`; secrets as `secrecy::SecretString`; `config::VARS` and `.env.schema` list the same names (a test checks).
- `crates/telemetry`: `telemetry::init(&config.telemetry)` once in `main` (the `/metrics` endpoint has no authentication: bind it to `127.0.0.1` or a private network). `tracing` logs, readable in debug builds and JSON in release (`LOG_FORMAT`); `metrics` with a Prometheus `/metrics` endpoint (`METRICS_ADDR`); OpenTelemetry OTLP/HTTP trace export behind the `otel` feature, off unless `OTEL_EXPORTER_OTLP_ENDPOINT` is set.
- `crates/invariant`: stops the program, at the caller's line, when a value only a bug could make missing is missing.
- Errors: a `thiserror` enum per library crate, `anyhow` only in binaries (`docs/starter/rules.md`).
- Secrets: Varlock reads the committed `.env.schema` and each person's git-ignored `.env.local` (`just run`); plain environment variables work without it. `docs/starter/secrets.md` covers onboarding, removing a teammate (rotate every value), and never committing production secrets.
- Profiling recipes for samply, dhat and tokio-console (`docs/starter/profiling.md`); a `profiling` Cargo profile; release profile with thin LTO and one codegen unit.
- Optional (`docker` question, default off): a `Dockerfile` (cargo-chef, distroless `cc-debian13`, uid 65532, base images pinned by digest and moved by Dependabot), an allowlist `.dockerignore`, `compose.yaml` (init, read-only, no capabilities, the API token as a secret file), `.env.example`, `.hadolint.yaml`; `docs/starter/docker.md` says why for each.
- `fuzz/` with one cargo-fuzz target and its own `Cargo.lock` (Dependabot updates it), `.cargo/mutants.toml`.

## Who owns what
`copier update` overwrites template-owned files and never touches project-owned ones (`_skip_if_exists` in `copier.yml`). `copier copy --overwrite` into an existing project keeps project-owned files too.

- Template-owned: `.config/` but `nextest.toml` (lints, deny base, jscpd, `starter.just` recipes, `lefthook.yml` hooks, `scripts/`), `docs/starter/`, `.claude/hooks/`, `.github/workflows/rust-starter*.yml`.
- Project-owned: `AGENTS.md`, `CLAUDE.md`, `justfile`, `project.just`, `lefthook.yml` (extends `.config/lefthook.yml`), `Cargo.toml`, `Cargo.lock`, `lints.toml` (extra lints, debt), `clippy.toml` (bans), `deny.toml` (bans, wrappers), `guards.toml` (what may differ from the starter, and why), `rust-toolchain.toml`, `rustfmt.toml`, `.editorconfig`, `.config/nextest.toml`, `.gitignore`, `.env.schema`, `.github/dependabot.yml`, `.claude/settings.json`, `.cargo/mutants.toml`, `README.md`, `docs/brief.md`, `docs/shared-modules.md`, `crates/`, `fuzz/`, and with `docker=true` `Dockerfile`, `.dockerignore`, `compose.yaml`, `.env.example`, `.hadolint.yaml`.

Your own CI goes in any other workflow file (e.g. `ci.yml`). The `justfile` imports `.config/starter.just`; a recipe in `justfile` or `project.just` with the same name replaces the starter's. A gate you replace also needs a line in `guards.toml`. Example: if your CI tests crate by crate, write your own `test`, because `cargo nextest run --workspace` builds everything at once and cargo's feature unification can change a dependency's behaviour compared with `-p crate`. Variables work the same way: `test`, `cover` and `mutants` use `test_features` (default `--all-features`), so a project whose test features need a database or a sandbox sets `test_features := "--features fast-tests"` in `justfile` (with `set allow-duplicate-variables`, which new projects have) instead of copying the recipes. Coverage instrumentation writes profile data when a test process exits, so a test whose child runs under a file-size rlimit (`prlimit --fsize`) dies with SIGXFSZ only under `just cover`; give that child `LLVM_PROFILE_FILE=/dev/null`.
`.claude/settings.json` is written once: after an update, compare it with `template/.claude/settings.json.jinja` here and merge new hooks or permissions by hand.
`just lints` writes `.config/lints.toml` plus `lints.toml` into the end of `Cargo.toml`; `just check` fails when they drift.
`copier update` never adds or deletes `.github/workflows/rust-starter-nightly.yml`, whatever `nightly` says: it refreshes a copy the project has and leaves it out once the project deletes it. To turn it on later: `copier copy --overwrite -d nightly=true` (existing files are kept).

## Adopt in an existing project (debt mode)
1. Commit everything. Run `uvx copier copy --overwrite --defaults -d adopt=true -d project_name=<name> gh:Rasbandit/rust-starter .` in the project. Project-owned files that exist are kept (check with `git status`); adopting writes no sample crates, no `fuzz/`, no `docs/brief.md`, no `.env.schema` or `.cargo/mutants.toml` (they describe the sample crates), no nightly workflow (`-d nightly=true` to have it), leaves the sample-crate rules out of `docs/starter/rules.md`, and leaves the Claude Code plugin off.
2. Run `just wiring` (`.config/scripts/wiring-check.sh` if your `justfile` has no import yet) and fix what it lists: add `set allow-duplicate-recipes` and `import '.config/starter.just'` to your `justfile`, link `docs/starter/rules.md` from `AGENTS.md`, ignore `.env.local` and `.env.*.local`, and add `extends: [.config/lefthook.yml]` to your `lefthook.yml` (or keep your own hooks, step 3). The starter writes nothing into your `scripts/`, and `.config/nextest.toml` only when you have none.
3. If `core.hooksPath` is set, lefthook cannot install. Either keep your hooks: commit them in that directory (default `.githooks/`) and have `commit-msg` run `.config/scripts/commit-msg.sh "$1"` and `pre-commit` run `.config/scripts/gitleaks-staged.sh` next to your own steps; `just setup` and `just wiring` then accept them without a `lefthook.yml`. Or switch to lefthook: `core.hooksPath` is shared by every worktree of the repo, so tell everyone working in other worktrees before you `git config --unset core.hooksPath`, and move old hooks into your `lefthook.yml` (project-owned) or `lefthook-local.yml`.
4. Set `rust-version` in `[workspace.package]`. Add `llvm-tools` to `components` in your `rust-toolchain.toml` (`just cover` needs it; without it, the first coverage run installs it). Merge these `clippy.toml` keys by hand, keeping any threshold you already enforce: `allow-unwrap-in-tests`, `allow-expect-in-tests`, `allow-panic-in-tests`, `allow-indexing-slicing-in-tests`, `allow-print-in-tests`, `allow-dbg-in-tests` (all `true`), `max-fn-params-bools = 0`, and a `disallowed-methods` entry per shared module.
5. Run `just lints`: it moves your `[workspace.lints]` tables into `lints.toml`. Give each crate `[lints] workspace = true` (`just lints-check` lists the ones missing it). A crate in `workspace.exclude` with its own copy of the lints is not updated: copy the block by hand.
6. Run `just debt`. Each clippy, rustc and rustdoc lint the code fails today (with and without `--all-features`) is added to `lints.toml` as `allow`, with its hit count; then `just lint` and `just doc` pass. It warns when it allows a lint `clippy.toml` tunes by threshold (allowing it turns it off; set the threshold instead). It prints a `deny.toml` block for any advisories `just deny` reports; a table in `deny.toml` replaces the template's, and `just deny` says which ones it replaced.
7. Add a row to `docs/shared-modules.md` for each library crate (`just modules` lists them), and pin the actions in your own workflows (`just workflows`).
8. Pay the debt one line at a time: delete a line, run `just lint`, fix the hits. Run `just debt` again after a template update adds lints. CI's `guards` job fails when a count goes up, or when you add an `allow` by hand with no reason in its comment.

Existing copies pass once `origin/main` has them; `just dup` fails only on new ones. typos has no baseline: accept existing hits in `_typos.toml` as narrowly as you can, an identifier in `[default.extend-identifiers]` or an exact string in `[default] extend-ignore-re`, not `[default.extend-words]` (a word there is allowed everywhere, so `nd` would hide every later typo of `and`). To use the sample crates or `fuzz/`, render a new project and copy them over.

## Upgrading a project made before the justfile split
`justfile`, `AGENTS.md`, `CLAUDE.md`, `.gitignore`, `.claude/settings.json` and `rust-toolchain.toml` are now project-owned, so `copier update` leaves your old copies. CI runs `.config/scripts/wiring-check.sh` before `just check` and fails until you:
1. Replace `justfile` with the starter's `template/justfile` (your recipes go below it, or stay in `project.just`).
2. Move project rules into `AGENTS.md` and link `docs/starter/rules.md` from it; `CLAUDE.md` becomes `@AGENTS.md` and `@docs/starter/rules.md`.
3. Add `.env.local` and `.env.*.local` to `.gitignore`, and replace `lefthook.yml` with the starter's `template/lefthook.yml` (it extends `.config/lefthook.yml`; add your hooks below). The scripts now live in `.config/scripts/`, and `rust-starter.yml` replaces the old `ci.yml`.
4. `copier update` never deletes a path an older starter wrote and this one dropped (`scripts/*.sh`, `.github/workflows/ci.yml`), since your project may have made it its own. `just wiring` lists each one that is still an unchanged old starter copy: `git rm` it. A changed one is yours and stays.

## Agent rules research
[`docs/agent-rules-research.md`](docs/agent-rules-research.md): public Rust rules and skills for AI agents, and what was adopted.
