# Changelog

## Unreleased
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

## 0.1.0
- First version: strict lints, CI, git hooks, agent rules and hooks, shared-module table.
