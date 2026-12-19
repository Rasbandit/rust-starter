//! The application.

#[cfg(all(feature = "dhat-heap", not(test)))]
#[global_allocator]
static ALLOC: dhat::Alloc = dhat::Alloc;

fn main() -> anyhow::Result<()> {
    #[cfg(all(feature = "dhat-heap", not(test)))]
    let _heap = dhat::Profiler::new_heap();
    let config = config::Config::from_env()?;
    let _telemetry = telemetry::init(&config.telemetry)?;
    tracing::info!(
        format = ?config.telemetry.log_format,
        api_token_set = config.api_token.is_some(),
        "started"
    );
    metrics::counter!("app_starts_total").increment(1);
    Ok(())
}
