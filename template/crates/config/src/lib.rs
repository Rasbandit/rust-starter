//! The one home for settings and limits.

/// The log filter, from `LOG_FILTER`.
#[must_use]
#[expect(clippy::disallowed_methods, reason = "this crate is the one that reads the environment")]
pub fn log_filter() -> String {
    std::env::var("LOG_FILTER").unwrap_or_else(|_| "info".to_owned())
}
