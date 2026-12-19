# Starter rules for AI agents and contributors

Template-owned: `copier update` overwrites this file. Project rules go in `AGENTS.md`, which links here (`just wiring` fails if neither `AGENTS.md` nor `CLAUDE.md` does).

## Reuse first
- Before writing a helper, type or constant, read [`docs/shared-modules.md`](../shared-modules.md) and search `crates/`. Extend what exists.
- A second copy of any logic means: move it to one module, repoint every caller, add a row to the table, and ban the raw call in `clippy.toml` (skill: `new-module`). `just dup` fails on copied blocks.
- Deduplicate knowledge, not look-alike text: code that looks the same but encodes different decisions stays separate.
- One public path per item: after a move, repoint callers; leave no re-export alias behind.
- Settings, limits, secrets and environment variables live only in `crates/config`. Each variable is listed once in `config::VARS` and in `.env.schema`; a test keeps the two in step.
- Logs, metrics and traces start in `crates/telemetry` (`telemetry::init`, once, in `main`). Use the `tracing` and `metrics` macros everywhere else.
- A crate may use a library only as `deny.toml` allows (`wrappers`).

## Errors
- A library crate returns its own `Error` enum, built with `thiserror`: one variant per thing a caller can act on, with the source error in `#[source]` / `#[from]`. No `Box<dyn Error>`, no `String` errors.
- Only binaries use `anyhow`, at the top (`main`), adding context with `.context("...")`. `deny.toml` lets only `app` depend on `anyhow`; add other binaries to its `wrappers`.
- Never put a secret in an error or a log field. Secrets are `secrecy::SecretString`, which prints as `[REDACTED]`.
- Panics are bugs: `unwrap`, `expect`, `panic!` and indexing are lint errors outside tests.

## Code
- Write the failing test first. A test checks behaviour, not a restated constant or the implementation's own logic.
- No bool parameters: use an enum or two functions.
- Exceptions are `#[expect(lint, reason = "...")]`, never `#[allow]`.

## Gates
- Warnings are errors. Do not loosen a lint or a gate, and do not edit template-owned files (`.config/`, `docs/starter/`, `.claude/hooks/`), or weaken `lefthook.yml` or `justfile` recipes; ask.
- `just check` must pass before work is done. It runs every gate and lists the ones that failed. The Stop hook lints the crates you changed; it lets you stop on a second try, so a red lint there is still your work to fix.
- Changed lines need tests: `just cover` fails below the coverage floor on the lines this branch changed.
- Every crate has `[lints] workspace = true` (`just lints-check` fails otherwise).
- When a correction repeats, use the `promote-pattern` skill.
