# Profiling (development)

Template-owned. Profile the `profiling` build (`Cargo.toml`: release speed plus line tables, nothing stripped), never a debug build.

## CPU: samply
Where the time goes, as a flame graph in the Firefox Profiler.

```sh
cargo install --locked samply
just profile            # builds target/profiling/app, then samply record; pass app args after
```

On Linux samply needs perf events: if it says so, run `echo 1 | sudo tee /proc/sys/kernel/perf_event_paranoid` (resets on reboot).

## Heap: dhat
Allocations: how many, how big, how long they live, and from where.

```sh
just profile-heap       # runs app with the dhat-heap feature; writes dhat-heap.json on exit
```

Open `dhat-heap.json` in the viewer at <https://nnethercote.github.io/dh_view/dh_view.html>. The feature swaps in dhat's global allocator (see `crates/app/src/main.rs`), so the program runs slower; never ship it. In a test, `dhat::Profiler::builder().testing().build()` plus `dhat::assert!` can pin an allocation budget.

## Async tasks: tokio-console
Which tasks are busy, idle or stuck, once the app runs on tokio.

1. Add `console-subscriber` to the app crate and enable tokio's `tracing` feature.
2. In `crates/telemetry`, add `console_subscriber::spawn()` as one more layer in `init` (behind a `console` feature, so production builds do not carry it).
3. Run with the unstable instrumentation turned on, then attach:
   ```sh
   cargo install --locked tokio-console
   RUSTFLAGS="--cfg tokio_unstable" cargo run --features telemetry/console
   tokio-console          # in another terminal; connects to 127.0.0.1:6669
   ```

`--cfg tokio_unstable` changes every crate's build flags, so the next normal build rebuilds everything.

## Metrics while it runs
With `METRICS_ADDR=127.0.0.1:9000`, `curl -s 127.0.0.1:9000/metrics` shows every `metrics::counter!`, `gauge!` and `histogram!` value.
