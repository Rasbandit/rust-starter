---
name: new-module
description: Create a shared module (helper, type, wrapper around a library) or extract repeated logic into one. Use before writing any helper that more than one place could call.
---

1. Search first: read `docs/shared-modules.md`, then grep `crates/` by behaviour (what it does), not only by name. If something close exists, extend it and stop here.
2. Write the failing test, then the module: a function in an existing crate, or a new crate `crates/<name>` (copy `crates/config/Cargo.toml`, keep `[lints] workspace = true`, add it to `[workspace.dependencies]`).
3. Repoint every existing copy to the module in the same change. `just dup` must pass.
4. Add a row to `docs/shared-modules.md`: need, module, what enforces it.
5. Ban the raw call it replaces in `clippy.toml` (`disallowed-methods`, `disallowed-types` or `disallowed-macros`, with a `reason` that names the module). The module itself uses `#[expect(clippy::disallowed_methods, reason = "...")]`.
6. If it wraps a library, add `{ crate = "<lib>", wrappers = ["<name>"], reason = "..." }` to `deny` in `deny.toml`.
7. Prove the ban: call the raw API once outside the module, run `just lint`, see it fail, delete the call. Run `just check`.
