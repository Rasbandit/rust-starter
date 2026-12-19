# rust-starter

A copier template for strict Rust workspaces where AI agents reuse shared modules instead of copying code.

New project: `uvx copier copy gh:Rasbandit/rust-starter <new-dir>`, then `git init && just setup`, then run the `project-kickoff` skill in Claude Code.
Update a project: `uvx copier update` inside it, then `just lints && just check`.
Claude Code skills (`new-module`, `promote-pattern`, `project-kickoff`): generated projects enable them; elsewhere run
`/plugin install rust-kit --marketplace Rasbandit/rust-starter`.

## Gates
`just check` runs all of these; `./check.sh` here proves each one rejects a bad example.

| Gate | Tool | Recipe |
|---|---|---|
| Strict lints, warnings as errors, shared-module bans | clippy (`.config/lints.toml`, `clippy.toml`) | `just lint` |
| Unused code / unused dependencies | rustc `dead_code`, `unreachable_pub` / cargo-shear | `just lint` / `just unused` |
| Copy-paste: a copy that `origin/main` lacks fails | jscpd | `just dup` |
| Crate boundaries: which crate may use a library | cargo-deny `wrappers` (`deny.toml`) | `just deny` |
| Secrets | gitleaks, on commit and in CI | lefthook / `just secrets` |
| Commit subject: conventional, at most 50 chars | `scripts/commit-msg.sh`, on commit and in CI | `just commits BASE HEAD` |
| Minimum Rust version (`rust-version`) builds | rustup + cargo | `just msrv` |

CI: each project's `ci.yml` calls `.github/workflows/rust-ci.yml` here (jobs: check, msrv, commits, secrets).
Dependabot: weekly, grouped, 3-day cooldown. Claude Code Stop hook: clippy on the crates changed since the merge base with `origin/main`.

## Who owns what
`copier update` overwrites template-owned files and never touches project-owned ones (`_skip_if_exists` in `copier.yml`).

- Template-owned: `.config/` (lints, deny base, jscpd), `scripts/`, `justfile`, `lefthook.yml`, `AGENTS.md`, `.claude/`, `.github/`.
- Project-owned: `Cargo.toml`, `Cargo.lock`, `lints.toml` (extra lints, debt), `clippy.toml` (bans), `deny.toml` (bans, wrappers), `project.just`, `docs/brief.md`, `docs/shared-modules.md`, `crates/`.

`just lints` writes `.config/lints.toml` plus `lints.toml` into the end of `Cargo.toml`; `just check` fails when they drift.

## Adopt in an existing project (debt mode)
1. Commit everything. Run `uvx copier copy --exclude crates gh:Rasbandit/rust-starter .` in the project; project-owned files that exist are kept. Set `rust-version` in `[workspace.package]`, and replace the sample bans in `clippy.toml` with your own.
2. Move any `[workspace.lints]` entries from `Cargo.toml` into `lints.toml` (same format: `clippy.name = "level"`), and give each crate `[lints] workspace = true`.
3. Run `just debt`. Each lint the code fails today is added to `lints.toml` as `allow`, with its hit count, then `just lint` passes.
4. Pay the debt one line at a time: delete a line, run `just lint`, fix the hits. Run `just debt` again after a template update adds lints.

Debt mode covers clippy and rustc lints; rustdoc warnings and existing copies are not listed (`just dup` only fails on new copies once `origin/main` exists).

## Agent rules research
[`docs/agent-rules-research.md`](docs/agent-rules-research.md): public Rust rules and skills for AI agents, and what was adopted.
