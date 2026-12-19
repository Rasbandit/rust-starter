# Shared modules

Project-owned. One row per shared module; add rows with the `new-module` skill.

| Need | Use | Enforced by |
|---|---|---|
| Setting, limit, environment variable | `crates/config` | `clippy.toml` (`std::env::var*`) |
