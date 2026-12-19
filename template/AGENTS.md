# Rules for AI agents and contributors

- Before writing a helper, type or constant, read [`docs/shared-modules.md`](docs/shared-modules.md) and search `crates/`. Extend what exists.
- A second copy of any logic means: move it to one module, repoint every caller, add a row to the table, and ban the raw call in `clippy.toml` if it can be banned.
- Settings, limits and environment variables live only in `crates/config`.
- Write the failing test first.
- Warnings are errors. Do not loosen a lint or a gate; ask.
- `just check` must pass before work is done.
