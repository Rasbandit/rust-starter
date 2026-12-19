# Rules for AI agents and contributors

Template-owned: `copier update` overwrites this file. Project rules go in `docs/brief.md`.

## Reuse first
- Before writing a helper, type or constant, read [`docs/shared-modules.md`](docs/shared-modules.md) and search `crates/`. Extend what exists.
- A second copy of any logic means: move it to one module, repoint every caller, add a row to the table, and ban the raw call in `clippy.toml` (skill: `new-module`). `just dup` fails on copied blocks.
- Deduplicate knowledge, not look-alike text: code that looks the same but encodes different decisions stays separate.
- One public path per item: after a move, repoint callers; leave no re-export alias behind.
- Settings, limits and environment variables live only in `crates/config`.
- A crate may use a library only as `deny.toml` allows (`wrappers`).

## Code
- Write the failing test first. A test checks behaviour, not a restated constant or the implementation's own logic.
- No bool parameters: use an enum or two functions.
- Exceptions are `#[expect(lint, reason = "...")]`, never `#[allow]`.

## Gates
- Warnings are errors. Do not loosen a lint or a gate, and do not edit template-owned files (`.config/`, `scripts/`, `justfile`, `lefthook.yml`, this file); ask.
- `just check` must pass before work is done. The Stop hook lints the crates you changed; it lets you stop on a second try, so a red lint there is still your work to fix.
- Every crate has `[lints] workspace = true` (`just lints-check` fails otherwise).
- When a correction repeats, use the `promote-pattern` skill.
