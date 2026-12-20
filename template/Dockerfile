# syntax=docker/dockerfile:1
# Project-owned. Builds the release binary and runs it on distroless: no shell, no package
# manager, non-root (docs/starter/docker.md).
# Base images are pinned by digest (the tag is for reading); Dependabot moves them. Keep the
# builder's Rust at or above `rust-version`, and its Debian release equal to the runtime's
# (trixie = debian13), so the binary finds the glibc it was linked against.

# cargo-chef: dependencies build in their own layer, reused until Cargo.toml or Cargo.lock
# change. A layer survives in the GitHub Actions cache (cache-to: type=gha); a cache mount does not.
FROM rust:1.100.0-slim-trixie@sha256:24516ae4487ab804e3db145c93f7240e58e225587ab9b7c62ea31a218727bf67 AS chef
RUN cargo install cargo-chef --locked --version 0.1.78
WORKDIR /src

FROM chef AS planner
COPY . .
RUN cargo chef prepare --recipe-path recipe.json

FROM chef AS build
ARG BIN=app
COPY --from=planner /src/recipe.json recipe.json
# The registry cache mount speeds local rebuilds; CI relies on the layer above.
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    cargo chef cook --release --locked --recipe-path recipe.json
COPY . .
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    cargo build --release --locked --bin "$BIN" && cp "target/release/$BIN" /app

FROM gcr.io/distroless/cc-debian13:nonroot@sha256:147226966a55b5d45e282d5c504872f2b0abcc2ef2a3a7eba44f8e175f872bdd
COPY --from=build /app /usr/local/bin/app
# Numeric, so runAsNonRoot and similar checks can verify it (65532 is distroless `nonroot`).
USER 65532:65532
# Exec form, so the binary gets SIGTERM itself. compose.yaml adds an init process (`init: true`).
# No HEALTHCHECK: distroless has no shell or curl. Give the binary a `healthcheck` subcommand and
# add `HEALTHCHECK CMD ["/usr/local/bin/app", "healthcheck"]`, or let the orchestrator probe it.
ENTRYPOINT ["/usr/local/bin/app"]
