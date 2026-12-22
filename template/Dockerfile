# syntax=docker/dockerfile:1
# Project-owned. Builds the release binary and runs it on distroless: no shell, no package
# manager, non-root (docs/starter/docker.md).
# Base images are pinned by digest (the tag is for reading); Dependabot moves them. The builder's Rust is
# the one in rust-toolchain.toml and its Debian release the runtime's (trixie = debian13), so the binary
# finds the glibc it was linked against: `just docker-check` holds both.

# cargo-chef: dependencies build in their own layer, reused until Cargo.toml or Cargo.lock change. That
# saves time wherever the layer is still there: on your machine, and in CI on GitHub's runners (cache-to:
# type=gha; a cache mount is not kept there). On a runner of your own the CI job builds without a cache.
FROM rust:1.100.1-slim-trixie@sha256:bdf548b9314415469f081d13981d641e7720fb716ca288af2006993cdf8fd819 AS chef
# The project's own release files, checked by hash. Compiling it added about 40 s to every build without a cache.
ADD --unpack=true --checksum=sha256:aca691abfbfbbe00d482e0ed2249eec3091b65e96a0ce92947fb5b254d48b16d https://github.com/LukeMathWalker/cargo-chef/releases/download/v0.1.78/cargo-chef-x86_64-unknown-linux-musl.tar.xz /opt/
ADD --unpack=true --checksum=sha256:cd59b90fce5fa84c4189648fec33404ec5491791eebdb812df5e7fca8336408d https://github.com/LukeMathWalker/cargo-chef/releases/download/v0.1.78/cargo-chef-aarch64-unknown-linux-musl.tar.xz /opt/
RUN cp "/opt/cargo-chef-$(uname -m)-unknown-linux-musl/cargo-chef" /usr/local/cargo/bin/
WORKDIR /src

FROM chef AS planner
COPY . .
RUN cargo chef prepare --recipe-path recipe.json

FROM chef AS build
ARG BIN=app
COPY --from=planner /src/recipe.json recipe.json
# The registry cache mount speeds local rebuilds.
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
