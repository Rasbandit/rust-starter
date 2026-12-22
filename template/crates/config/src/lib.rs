//! The one home for settings, limits and secrets.
//!
//! Every value comes from an environment variable `NAME`, or from the file named by `NAME_FILE`
//! (a mounted secret, e.g. `/run/secrets/api_token`). [`VARS`] lists every name; `.env.schema`
//! documents the same names for people and Varlock, and a test keeps the two in step.

use std::net::SocketAddr;
use std::path::PathBuf;

pub use secrecy::{ExposeSecret, SecretString};

/// Log filter, `tracing` `EnvFilter` syntax.
pub const LOG_FILTER: &str = "LOG_FILTER";
/// Log format: `pretty` or `json`.
pub const LOG_FORMAT: &str = "LOG_FORMAT";
/// Address of the Prometheus `/metrics` endpoint.
pub const METRICS_ADDR: &str = "METRICS_ADDR";
/// OpenTelemetry OTLP/HTTP endpoint.
pub const OTEL_EXPORTER_OTLP_ENDPOINT: &str = "OTEL_EXPORTER_OTLP_ENDPOINT";
/// Token for an outside API (an example secret).
pub const API_TOKEN: &str = "API_TOKEN";
/// Every variable this crate reads, in `.env.schema` order.
pub const VARS: &[&str] =
    &[LOG_FILTER, LOG_FORMAT, METRICS_ADDR, OTEL_EXPORTER_OTLP_ENDPOINT, API_TOKEN];

/// The suffix that reads a value from a file instead.
const FILE_SUFFIX: &str = "_FILE";

/// Why the settings could not be read. Messages name the variable, never a value.
#[derive(Debug, thiserror::Error)]
pub enum Error {
    /// Both `NAME` and `NAME_FILE` are set.
    #[error("set {name} or {name}_FILE, not both")]
    Both {
        /// The variable.
        name: &'static str,
    },
    /// The variable is set but cannot be used as text.
    #[error("{name} is {problem}")]
    Unusable {
        /// The variable.
        name: &'static str,
        /// What is wrong with it.
        problem: &'static str,
    },
    /// `NAME_FILE` names a file that cannot be read.
    #[error("{name}_FILE: cannot read {}", path.display())]
    File {
        /// The variable.
        name: &'static str,
        /// The file `NAME_FILE` names.
        path: PathBuf,
        /// The read error.
        #[source]
        source: std::io::Error,
    },
    /// The value is not an address with a port.
    #[error("{name}: use host:port, e.g. 127.0.0.1:9000")]
    Address {
        /// The variable.
        name: &'static str,
        /// The parse error.
        #[source]
        source: std::net::AddrParseError,
    },
    /// The value is set but does not parse.
    #[error("{name}: {reason}")]
    Invalid {
        /// The variable.
        name: &'static str,
        /// What a valid value looks like.
        reason: &'static str,
    },
}

/// How logs are written.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LogFormat {
    /// Human-readable lines, for development.
    Pretty,
    /// One JSON object per line, for production log collectors.
    Json,
}

impl LogFormat {
    /// `pretty` or `json`; `None` for anything else.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "pretty" => Some(Self::Pretty),
            "json" => Some(Self::Json),
            _ => None,
        }
    }

    /// The format when `LOG_FORMAT` is unset: pretty in debug builds, JSON in release builds.
    #[must_use]
    pub const fn for_build() -> Self {
        if cfg!(debug_assertions) { Self::Pretty } else { Self::Json }
    }
}

/// Settings for logs, metrics and traces (the telemetry crate reads them).
#[derive(Clone, PartialEq, Eq)]
pub struct Telemetry {
    /// `LOG_FILTER`, default `info`.
    pub log_filter: String,
    /// `LOG_FORMAT`, default [`LogFormat::for_build`].
    pub log_format: LogFormat,
    /// `METRICS_ADDR`; `None` serves no metrics endpoint.
    pub metrics_addr: Option<SocketAddr>,
    /// `OTEL_EXPORTER_OTLP_ENDPOINT`; `None` exports no traces.
    pub otlp_endpoint: Option<String>,
}

/// Prints a user and password in the endpoint URL as `[REDACTED]`.
impl std::fmt::Debug for Telemetry {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Telemetry")
            .field("log_filter", &self.log_filter)
            .field("log_format", &self.log_format)
            .field("metrics_addr", &self.metrics_addr)
            .field("otlp_endpoint", &self.otlp_endpoint.as_deref().map(without_userinfo))
            .finish()
    }
}

/// `url` with any `user:password@` before the host replaced by `[REDACTED]@`.
fn without_userinfo(url: &str) -> String {
    let start = url.find("://").map_or(0, |i| i + 3);
    let rest = url.get(start..).unwrap_or_default();
    let host_end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    let scheme = url.get(..start).unwrap_or_default();
    rest.get(..host_end).and_then(|authority| authority.rfind('@')).map_or_else(
        || url.to_owned(),
        |at| format!("{scheme}[REDACTED]{}", rest.get(at..).unwrap_or_default()),
    )
}

/// Every setting the app reads.
#[derive(Debug)]
pub struct Config {
    /// Logs, metrics and traces.
    pub telemetry: Telemetry,
    /// `API_TOKEN`, an example secret. Prints as `[REDACTED]`; read it with `expose_secret()`.
    pub api_token: Option<SecretString>,
}

impl Config {
    /// Reads every setting from the process environment.
    ///
    /// # Errors
    /// A variable that is set twice (`NAME` and `NAME_FILE`), unreadable, or invalid.
    pub fn from_env() -> Result<Self, Error> {
        Self::from_lookup(env)
    }

    /// Reads every setting through `get`, which returns a variable's value (`None` when unset).
    /// Tests and fuzzers pass a map instead of the process environment.
    ///
    /// # Errors
    /// A variable that is set twice (`NAME` and `NAME_FILE`), unreadable, or invalid.
    pub fn from_lookup(
        get: impl Fn(&str) -> Result<Option<String>, &'static str>,
    ) -> Result<Self, Error> {
        let read = |name: &'static str| read(&get, name);
        let log_format = match read(LOG_FORMAT)? {
            None => LogFormat::for_build(),
            Some(v) => LogFormat::parse(&v)
                .ok_or(Error::Invalid { name: LOG_FORMAT, reason: "use pretty or json" })?,
        };
        let metrics_addr = read(METRICS_ADDR)?
            .map(|v| v.parse())
            .transpose()
            .map_err(|source| Error::Address { name: METRICS_ADDR, source })?;
        Ok(Self {
            telemetry: Telemetry {
                log_filter: read(LOG_FILTER)?.unwrap_or_else(|| "info".to_owned()),
                log_format,
                metrics_addr,
                otlp_endpoint: read(OTEL_EXPORTER_OTLP_ENDPOINT)?,
            },
            api_token: read(API_TOKEN)?.map(SecretString::from),
        })
    }
}

/// One variable from the process environment; `Err` names why it cannot be used.
#[expect(clippy::disallowed_methods, reason = "this crate is the one that reads the environment")]
fn env(name: &str) -> Result<Option<String>, &'static str> {
    match std::env::var(name) {
        Ok(v) => Ok(Some(v)),
        Err(std::env::VarError::NotPresent) => Ok(None),
        Err(std::env::VarError::NotUnicode(_)) => Err("not valid UTF-8"),
    }
}

/// `name` from `NAME` or from the file `NAME_FILE` names (one trailing newline dropped).
/// An empty value counts as unset, like an empty line in `.env.schema`.
fn read(
    get: &impl Fn(&str) -> Result<Option<String>, &'static str>,
    name: &'static str,
) -> Result<Option<String>, Error> {
    let get = |key: &str| get(key).map_err(|problem| Error::Unusable { name, problem });
    let value = get(name)?.filter(|v| !v.is_empty());
    let file = get(&format!("{name}{FILE_SUFFIX}"))?.filter(|v| !v.is_empty());
    match (value, file) {
        (Some(_), Some(_)) => Err(Error::Both { name }),
        (Some(v), None) => Ok(Some(v)),
        (None, None) => Ok(None),
        (None, Some(path)) => {
            let path = PathBuf::from(path);
            let text = std::fs::read_to_string(&path).map_err(|source| Error::File {
                name,
                path,
                source,
            })?;
            let text = text
                .strip_suffix('\n')
                .map_or(text.as_str(), |t| t.strip_suffix('\r').unwrap_or(t));
            Ok(Some(text.to_owned()).filter(|v| !v.is_empty()))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    fn from(pairs: &[(&str, &str)]) -> Result<Config, Error> {
        let map: HashMap<String, String> =
            pairs.iter().map(|(k, v)| ((*k).to_owned(), (*v).to_owned())).collect();
        Config::from_lookup(|k| Ok(map.get(k).cloned()))
    }

    #[test]
    fn defaults_when_nothing_is_set() {
        let c = from(&[]).unwrap();
        assert_eq!(c.telemetry.log_filter, "info");
        assert_eq!(c.telemetry.log_format, LogFormat::for_build());
        assert_eq!(c.telemetry.metrics_addr, None);
        assert_eq!(c.telemetry.otlp_endpoint, None);
        assert!(c.api_token.is_none());
    }

    #[test]
    fn reads_every_value() {
        let c = from(&[
            (LOG_FILTER, "debug,hyper=warn"),
            (LOG_FORMAT, "json"),
            (METRICS_ADDR, "127.0.0.1:9000"),
            (OTEL_EXPORTER_OTLP_ENDPOINT, "http://localhost:4318"),
            (API_TOKEN, "tok-123"),
        ])
        .unwrap();
        assert_eq!(c.telemetry.log_filter, "debug,hyper=warn");
        assert_eq!(c.telemetry.log_format, LogFormat::Json);
        assert_eq!(c.telemetry.metrics_addr, Some("127.0.0.1:9000".parse().unwrap()));
        assert_eq!(c.telemetry.otlp_endpoint.as_deref(), Some("http://localhost:4318"));
        assert_eq!(c.api_token.unwrap().expose_secret(), "tok-123");
        assert_eq!(
            from(&[(LOG_FORMAT, "pretty")]).unwrap().telemetry.log_format,
            LogFormat::Pretty
        );
    }

    #[test]
    fn an_empty_value_is_unset() {
        let c = from(&[(LOG_FILTER, ""), (API_TOKEN, "")]).unwrap();
        assert_eq!(c.telemetry.log_filter, "info");
        assert!(c.api_token.is_none());
    }

    #[test]
    fn invalid_values_name_the_variable() {
        let e = from(&[(LOG_FORMAT, "xml")]).unwrap_err();
        assert_eq!(e.to_string(), "LOG_FORMAT: use pretty or json");
        let e = from(&[(METRICS_ADDR, "nine thousand")]).unwrap_err();
        assert_eq!(e.to_string(), "METRICS_ADDR: use host:port, e.g. 127.0.0.1:9000");
        assert!(std::error::Error::source(&e).is_some());
    }

    #[test]
    fn a_value_that_is_not_unicode_is_an_error() {
        let e =
            Config::from_lookup(|k| if k == API_TOKEN { Err("not valid UTF-8") } else { Ok(None) })
                .unwrap_err();
        assert_eq!(e.to_string(), "API_TOKEN is not valid UTF-8");
    }

    #[test]
    fn a_secret_never_prints() {
        let c = from(&[(API_TOKEN, "tok-123")]).unwrap();
        let shown = format!("{c:?}");
        assert!(!shown.contains("tok-123"), "{shown}");
        assert!(shown.contains("REDACTED"), "{shown}");
    }

    #[test]
    fn an_endpoint_password_never_prints() {
        let c = from(&[(
            OTEL_EXPORTER_OTLP_ENDPOINT,
            "https://user:pw-123@otel.example:4318/v1?k=a@b",
        )])
        .unwrap();
        let shown = format!("{c:?}");
        assert!(!shown.contains("pw-123") && !shown.contains("user:"), "{shown}");
        assert!(shown.contains("https://[REDACTED]@otel.example:4318/v1?k=a@b"), "{shown}");
        assert_eq!(without_userinfo("http://localhost:4318/a@b"), "http://localhost:4318/a@b");
        assert_eq!(without_userinfo("u@host"), "[REDACTED]@host");
    }

    #[test]
    fn reads_a_mounted_secret_file() {
        let dir = std::env::temp_dir().join(format!("config-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("api_token");
        for (content, want) in
            [("tok-file\n", "tok-file"), ("tok-crlf\r\n", "tok-crlf"), ("two\n\n", "two\n")]
        {
            std::fs::write(&path, content).unwrap();
            let c = from(&[("API_TOKEN_FILE", path.to_str().unwrap())]).unwrap();
            assert_eq!(c.api_token.unwrap().expose_secret(), want);
        }
        std::fs::write(&path, "\n").unwrap();
        assert!(from(&[("API_TOKEN_FILE", path.to_str().unwrap())]).unwrap().api_token.is_none());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_missing_secret_file_names_the_variable_not_the_value() {
        let e = from(&[("API_TOKEN_FILE", "/nonexistent/api_token")]).unwrap_err();
        assert_eq!(e.to_string(), "API_TOKEN_FILE: cannot read /nonexistent/api_token");
        assert!(std::error::Error::source(&e).is_some());
    }

    #[test]
    fn a_value_and_a_file_together_are_an_error() {
        let e = from(&[(API_TOKEN, "a"), ("API_TOKEN_FILE", "/run/secrets/x")]).unwrap_err();
        assert_eq!(e.to_string(), "set API_TOKEN or API_TOKEN_FILE, not both");
    }

    #[test]
    fn reads_the_process_environment() {
        // PATH is set wherever tests run; an unlikely name is not.
        assert!(env("PATH").unwrap().is_some());
        assert_eq!(env("CONFIG_TEST_SURELY_UNSET_6f1c").unwrap(), None);
        Config::from_env().unwrap();
    }

    #[test]
    fn env_schema_lists_exactly_the_variables_read_here() {
        let schema =
            std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../.env.schema"))
                .unwrap();
        let names: Vec<&str> = schema
            .lines()
            .filter(|l| l.chars().next().is_some_and(|c| c.is_ascii_uppercase()))
            .filter_map(|l| l.split_once('=').map(|(k, _)| k.trim()))
            .collect();
        assert_eq!(names, VARS, ".env.schema and config::VARS differ");
    }
}
