# Shared modules

Project-owned. One row per shared module; add rows with the `new-module` skill.

| Need | Use | Enforced by |
|---|---|---|
| Setting, limit, secret, environment variable | `crates/config` (`Config::from_env`, `SecretString`) | `clippy.toml` (`std::env::var*`) |
| Logs, metrics, traces setup | `crates/telemetry` (`telemetry::init`) | `deny.toml` (`metrics-exporter-prometheus` wrappers) |
| A lookup that only a bug could make fail | `crates/invariant` (`must`, `item`, `item_mut`, `fit`) | clippy (`unwrap_used`, `expect_used`, `indexing_slicing`, `unreachable`) |
| Errors | `thiserror` enum per library crate; `anyhow` only in binaries | `deny.toml` (`anyhow` wrappers) |
