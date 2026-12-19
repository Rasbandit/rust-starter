//! Logs, metrics and traces, set up with one call in `main`:
//!
//! ```no_run
//! # fn main() -> Result<(), Box<dyn std::error::Error>> {
//! let config = config::Config::from_env()?;
//! let _telemetry = telemetry::init(&config.telemetry)?; // keep it alive until main returns
//! tracing::info!(port = 8080, "listening");
//! metrics::counter!("requests_total").increment(1);
//! # Ok(())
//! # }
//! ```
//!
//! - Logs: `tracing`, filtered by `LOG_FILTER`, readable lines in debug builds and JSON lines in
//!   release builds (`LOG_FORMAT` overrides).
//! - Metrics: the `metrics` macros; with `METRICS_ADDR` set, Prometheus scrapes
//!   `http://METRICS_ADDR/metrics`. The endpoint has no authentication: bind it to `127.0.0.1` or
//!   a private network, never a public interface.
//! - Traces: with the `otel` feature and `OTEL_EXPORTER_OTLP_ENDPOINT` set, spans are exported
//!   over OTLP/HTTP. Off by default.

use std::io::IsTerminal as _;

use config::{LogFormat, Telemetry};
use tracing_subscriber::layer::SubscriberExt as _;
use tracing_subscriber::util::SubscriberInitExt as _;
use tracing_subscriber::{EnvFilter, Layer as _};

/// Why telemetry could not start.
#[derive(Debug, thiserror::Error)]
pub enum Error {
    /// `LOG_FILTER` is not valid `EnvFilter` syntax.
    #[error("LOG_FILTER is invalid")]
    Filter(#[from] tracing_subscriber::filter::ParseError),
    /// A global subscriber was already set (`init` runs once per process).
    #[error("telemetry is already set up")]
    AlreadySet(#[from] tracing_subscriber::util::TryInitError),
    /// The Prometheus endpoint could not start (address in use, or a recorder already set).
    #[error("cannot start the metrics endpoint")]
    Metrics(#[from] metrics_exporter_prometheus::BuildError),
    /// The OTLP exporter could not be built.
    #[cfg(feature = "otel")]
    #[error("cannot build the OTLP exporter")]
    Otlp(#[from] opentelemetry_otlp::ExporterBuildError),
}

/// Keeps telemetry running; drop it at the end of `main` to flush exported spans.
#[derive(Debug, Default)]
#[must_use = "telemetry stops exporting when this is dropped"]
pub struct Guard {
    #[cfg(feature = "otel")]
    tracer: Option<opentelemetry_sdk::trace::SdkTracerProvider>,
}

impl Drop for Guard {
    fn drop(&mut self) {
        #[cfg(feature = "otel")]
        if let Some(provider) = self.tracer.take()
            && let Err(e) = provider.shutdown()
        {
            tracing::warn!(error = %e, "flushing traces failed");
        }
    }
}

/// Sets up logs, metrics and (with the `otel` feature) traces for this process. Call it once,
/// first thing in `main`, and keep the [`Guard`] until `main` returns.
///
/// # Errors
/// An invalid `LOG_FILTER`, a second call, a metrics address that cannot be bound, or an OTLP
/// exporter that cannot be built.
pub fn init(settings: &Telemetry) -> Result<Guard, Error> {
    let filter = EnvFilter::builder().parse(&settings.log_filter)?;
    let fmt = tracing_subscriber::fmt::layer()
        .with_writer(std::io::stderr)
        .with_ansi(std::io::stderr().is_terminal()); // no colour codes in files and pipes
    let fmt = match settings.log_format {
        LogFormat::Pretty => fmt.boxed(),
        LogFormat::Json => fmt.json().flatten_event(true).with_current_span(true).boxed(),
    };
    #[cfg(feature = "otel")]
    let (otel, tracer) = otel_layer(settings)?.unzip();
    #[cfg(not(feature = "otel"))]
    let otel: Option<tracing_subscriber::layer::Identity> = None;
    tracing_subscriber::registry().with(filter).with(fmt).with(otel).try_init()?;
    if let Some(addr) = settings.metrics_addr {
        metrics_exporter_prometheus::PrometheusBuilder::new().with_http_listener(addr).install()?;
        tracing::info!(%addr, "metrics at /metrics");
    }
    Ok(Guard {
        #[cfg(feature = "otel")]
        tracer,
    })
}

/// A tracing layer that exports spans through OpenTelemetry.
#[cfg(feature = "otel")]
type OtelLayer<S> =
    tracing_opentelemetry::OpenTelemetryLayer<S, opentelemetry_sdk::trace::SdkTracer>;

/// The layer that exports spans over OTLP/HTTP, and its provider (flushed on drop), when an
/// endpoint is set.
#[cfg(feature = "otel")]
fn otel_layer<S>(
    settings: &Telemetry,
) -> Result<Option<(OtelLayer<S>, opentelemetry_sdk::trace::SdkTracerProvider)>, Error>
where
    S: tracing::Subscriber + for<'span> tracing_subscriber::registry::LookupSpan<'span>,
{
    use opentelemetry::trace::TracerProvider as _;
    use opentelemetry_otlp::WithExportConfig as _;
    let Some(endpoint) = &settings.otlp_endpoint else { return Ok(None) };
    let exporter = opentelemetry_otlp::SpanExporter::builder()
        .with_http()
        .with_endpoint(format!("{}/v1/traces", endpoint.trim_end_matches('/')))
        .build()?;
    let provider = opentelemetry_sdk::trace::SdkTracerProvider::builder()
        .with_batch_exporter(exporter)
        .build();
    let layer = tracing_opentelemetry::layer().with_tracer(provider.tracer(env!("CARGO_PKG_NAME")));
    Ok(Some((layer, provider)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read as _, Write as _};

    fn settings() -> Telemetry {
        Telemetry {
            log_filter: "info".to_owned(),
            log_format: LogFormat::Json,
            metrics_addr: None,
            otlp_endpoint: None,
        }
    }

    // One test: `init` sets process-wide state, and `cargo test` runs tests in one process.
    #[test]
    fn sets_up_logs_and_metrics_once() {
        let bad = Telemetry { log_filter: "=[".to_owned(), ..settings() };
        assert!(matches!(init(&bad), Err(Error::Filter(_))));
        assert!(!tracing::dispatcher::has_been_set());

        let addr = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
        let _guard = init(&Telemetry { metrics_addr: Some(addr), ..settings() }).unwrap();
        assert!(tracing::dispatcher::has_been_set());
        metrics::counter!("telemetry_test_total").increment(3);
        let body = (0..50)
            .find_map(|_| {
                std::thread::sleep(std::time::Duration::from_millis(20));
                let mut s = std::net::TcpStream::connect(addr).ok()?;
                s.write_all(b"GET /metrics HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
                    .ok()?;
                let mut body = String::new();
                s.read_to_string(&mut body).ok()?;
                Some(body)
            })
            .unwrap();
        assert!(body.contains("telemetry_test_total 3"), "{body}");

        assert!(matches!(init(&settings()), Err(Error::AlreadySet(_))));
    }

    /// Answers one HTTP request with 200 and returns its first line.
    #[cfg(feature = "otel")]
    fn fake_collector() -> (String, std::thread::JoinHandle<String>) {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let seen = std::thread::spawn(move || {
            let (mut s, _) = listener.accept().unwrap();
            let mut head = Vec::new();
            let mut byte = [0_u8];
            while !head.ends_with(b"\r\n\r\n") && s.read(&mut byte).unwrap() == 1 {
                head.push(byte[0]);
            }
            s.write_all(b"HTTP/1.1 200 OK\r\ncontent-length: 0\r\n\r\n").unwrap();
            String::from_utf8_lossy(&head).lines().next().unwrap_or_default().to_owned()
        });
        (url, seen)
    }

    #[cfg(feature = "otel")]
    #[test]
    fn exports_spans_to_the_endpoint_and_flushes_on_drop() {
        use tracing_subscriber::Registry;
        assert!(otel_layer::<Registry>(&settings()).unwrap().is_none());

        let (url, seen) = fake_collector();
        let with = Telemetry { otlp_endpoint: Some(url), ..settings() };
        let (layer, provider) = otel_layer::<Registry>(&with).unwrap().unwrap();
        tracing::subscriber::with_default(Registry::default().with(layer), || {
            tracing::info_span!("exported").in_scope(|| {});
        });
        drop(Guard { tracer: Some(provider.clone()) });
        assert_eq!(seen.join().unwrap(), "POST /v1/traces HTTP/1.1");
        assert!(provider.shutdown().is_err(), "dropping the guard shuts the provider down");
    }
}
