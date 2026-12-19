# rust-starter

A copier template for strict Rust workspaces where AI agents reuse shared modules instead of copying code.

New project: `uvx copier copy gh:Rasbandit/rust-starter <new-dir>`, then `git init && just setup`, then run the `project-kickoff` skill in Claude Code.
Update a project: `uvx copier update` inside it, then `just wiring && just lints && just check`. See "Upgrading" below for projects made before the justfile split.
Claude Code skills (`new-module`, `promote-pattern`, `project-kickoff`): new projects enable them (the `claude_plugin` question); elsewhere run
`/plugin install rust-kit --marketplace Rasbandit/rust-starter`.

## Gates
`just check` runs every gate, even after one fails, and lists the failed ones; `./check.sh` here proves each gate rejects a bad example.

| Gate | Tool | Recipe |
|---|---|---|
| Strict lints, warnings as errors, shared-module bans | clippy (`.config/lints.toml`, `clippy.toml`) | `just lint` |
| Unused code / unused dependencies | rustc `dead_code`, `unreachable_pub` / cargo-shear | `just lint` / `just unused` |
| Copy-paste: a copy that `origin/main` lacks fails | jscpd | `just dup` |
| Crate boundaries: which crate may use a library | cargo-deny `wrappers` (`deny.toml`) | `just deny` |
| Errors: only binaries use `anyhow` | cargo-deny `wrappers` | `just deny` |
| Tests, doctests | cargo-nextest, `cargo test --doc` | `just test` |
| Coverage floor (80%) on the lines a branch changes | cargo-llvm-cov + diff-cover | `just cover` (CI: pull requests) |
| No secret value in `.env.schema` | `.config/scripts/env-check.sh` | `just env-check` |
| Project files wired to the starter (justfile import, rules link, lefthook extends, `.env.local` ignored) | `.config/scripts/wiring-check.sh` | `just wiring` |
| Secrets in commits | gitleaks, on commit and in CI | lefthook / `just secrets` |
| Commit subject: conventional, at most 50 chars | `.config/scripts/commit-msg.sh`, on commit and in CI | `just commits BASE HEAD` |
| Minimum Rust version (`rust-version`) builds | rustup + cargo | `just msrv` |
| Fuzzing: no input crashes a target | cargo-fuzz (nightly) | `just fuzz` (CI: nightly) |
| Mutation testing: tests catch every mutant | cargo-mutants | `just mutants` (CI: nightly) |

CI: each project's `.github/workflows/rust-starter.yml` calls `.github/workflows/rust-ci.yml` here (jobs: scope, check, msrv, coverage, commits, secrets), and `rust-starter-nightly.yml` calls `rust-nightly.yml` (fuzz, mutants), both pinned to the starter commit the project was rendered from. A pull request that changes only docs (`*.md`, `docs/`, `LICENSE`) skips the Rust build: `check` runs only `wiring` and `typos`, and the skipped msrv and coverage jobs count as passed for required checks. The concurrency group includes the workflow name, so it never cancels the project's own workflows, and the Rust cache uses its own prefix key. Inputs: `docs-only` (regex), `coverage-floor`. Third-party actions are pinned to commit SHAs; downloads are checksummed.
Dependabot: weekly, grouped, 3-day cooldown, `build(deps):` subjects (exempt from the 50-char limit). Claude Code Stop hook and pre-push: clippy on the crates changed since the merge base with `origin/main` (pre-push lints the workspace when a shared file such as `Cargo.lock` or `lints.toml` changed; the Stop hook says to).

## What a new project gets
- `crates/config`: every setting from `NAME` or a mounted file `NAME_FILE`; secrets as `secrecy::SecretString`; `config::VARS` and `.env.schema` list the same names (a test checks).
- `crates/telemetry`: `telemetry::init(&config.telemetry)` once in `main` (the `/metrics` endpoint has no authentication: bind it to `127.0.0.1` or a private network). `tracing` logs, readable in debug builds and JSON in release (`LOG_FORMAT`); `metrics` with a Prometheus `/metrics` endpoint (`METRICS_ADDR`); OpenTelemetry OTLP/HTTP trace export behind the `otel` feature, off unless `OTEL_EXPORTER_OTLP_ENDPOINT` is set.
- Errors: a `thiserror` enum per library crate, `anyhow` only in binaries (`docs/starter/rules.md`).
- Secrets: Varlock reads the committed `.env.schema` and each person's git-ignored `.env.local` (`just run`); plain environment variables work without it. `docs/starter/secrets.md` covers onboarding, removing a teammate (rotate every value), and never committing production secrets.
- Profiling recipes for samply, dhat and tokio-console (`docs/starter/profiling.md`); a `profiling` Cargo profile; release profile with thin LTO and one codegen unit.
- `fuzz/` with one cargo-fuzz target and its own `Cargo.lock` (Dependabot updates it), `.cargo/mutants.toml`.

## Who owns what
`copier update` overwrites template-owned files and never touches project-owned ones (`_skip_if_exists` in `copier.yml`). `copier copy --overwrite` into an existing project keeps project-owned files too.

- Template-owned: `.config/` (lints, deny base, jscpd, `starter.just` recipes, `lefthook.yml` hooks, `scripts/`), `docs/starter/`, `.claude/hooks/`, `.github/workflows/rust-starter*.yml`.
- Project-owned: `AGENTS.md`, `CLAUDE.md`, `justfile`, `project.just`, `lefthook.yml` (extends `.config/lefthook.yml`), `Cargo.toml`, `Cargo.lock`, `lints.toml` (extra lints, debt), `clippy.toml` (bans), `deny.toml` (bans, wrappers), `rust-toolchain.toml`, `rustfmt.toml`, `.gitignore`, `.env.schema`, `.github/dependabot.yml`, `.claude/settings.json`, `.cargo/mutants.toml`, `README.md`, `docs/brief.md`, `docs/shared-modules.md`, `crates/`, `fuzz/`.

Your own CI goes in any other workflow file (e.g. `ci.yml`). The `justfile` imports `.config/starter.just`; a recipe in `justfile` or `project.just` with the same name replaces the starter's. Example: if your CI tests crate by crate, write your own `test`, because `cargo nextest run --workspace` builds everything at once and cargo's feature unification can change a dependency's behaviour compared with `-p crate`.
`.claude/settings.json` is written once: after an update, compare it with `template/.claude/settings.json.jinja` here and merge new hooks or permissions by hand.
`just lints` writes `.config/lints.toml` plus `lints.toml` into the end of `Cargo.toml`; `just check` fails when they drift.

## Adopt in an existing project (debt mode)
1. Commit everything. Run `uvx copier copy --overwrite --defaults -d adopt=true -d project_name=<name> gh:Rasbandit/rust-starter .` in the project. Project-owned files that exist are kept (check with `git status`); adopting writes no sample crates, no `fuzz/`, no `docs/brief.md`, and leaves the Claude Code plugin off.
2. Run `just wiring` (`.config/scripts/wiring-check.sh` if your `justfile` has no import yet) and fix what it lists: add `set allow-duplicate-recipes` and `import '.config/starter.just'` to your `justfile`, link `docs/starter/rules.md` from `AGENTS.md`, ignore `.env.local` and `.env.*.local`, and add `extends: [.config/lefthook.yml]` to your `lefthook.yml`. The starter writes nothing into your `scripts/` or `.config/nextest.toml`.
3. If `core.hooksPath` is set, `just setup` stops: lefthook cannot install while it is set, and it is shared by every worktree of the repo, so tell everyone working in other worktrees before you `git config --unset core.hooksPath`. Move old hooks into your `lefthook.yml` (project-owned) or `lefthook-local.yml`.
4. Set `rust-version` in `[workspace.package]`. Merge these `clippy.toml` keys by hand, keeping any threshold you already enforce: `allow-unwrap-in-tests`, `allow-expect-in-tests`, `allow-panic-in-tests`, `allow-indexing-slicing-in-tests` (all `true`), `max-fn-params-bools = 0`, and a `disallowed-methods` entry per shared module.
5. Run `just lints`: it moves your `[workspace.lints]` tables into `lints.toml`. Give each crate `[lints] workspace = true` (`just lints-check` lists the ones missing it). A crate in `workspace.exclude` with its own copy of the lints is not updated: copy the block by hand.
6. Run `just debt`. Each clippy, rustc and rustdoc lint the code fails today (with and without `--all-features`) is added to `lints.toml` as `allow`, with its hit count; then `just lint` and `just doc` pass. It warns when it allows a lint `clippy.toml` tunes by threshold (allowing it turns it off; set the threshold instead). It prints a `deny.toml` block for any advisories `just deny` reports; a table in `deny.toml` replaces the template's, and `just deny` says which ones it replaced.
7. Pay the debt one line at a time: delete a line, run `just lint`, fix the hits. Run `just debt` again after a template update adds lints.

Existing copies pass once `origin/main` has them; `just dup` fails only on new ones. typos has no baseline: accept existing words in `_typos.toml` (`[default.extend-words]`). To use the sample crates or `fuzz/`, render a new project and copy them over.

## Upgrading a project made before the justfile split
`justfile`, `AGENTS.md`, `CLAUDE.md`, `.gitignore`, `.claude/settings.json` and `rust-toolchain.toml` are now project-owned, so `copier update` leaves your old copies. CI runs `.config/scripts/wiring-check.sh` before `just check` and fails until you:
1. Replace `justfile` with the starter's `template/justfile` (your recipes go below it, or stay in `project.just`).
2. Move project rules into `AGENTS.md` and link `docs/starter/rules.md` from it; `CLAUDE.md` becomes `@AGENTS.md` and `@docs/starter/rules.md`.
3. Add `.env.local` and `.env.*.local` to `.gitignore`, and replace `lefthook.yml` with the starter's `template/lefthook.yml` (it extends `.config/lefthook.yml`; add your hooks below). Old `scripts/` copies are removed; the scripts now live in `.config/scripts/`. Delete `.github/workflows/ci.yml` if `copier update` left it; `rust-starter.yml` replaces it.

## Agent rules research
[`docs/agent-rules-research.md`](docs/agent-rules-research.md): public Rust rules and skills for AI agents, and what was adopted.
