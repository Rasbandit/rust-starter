# Container files (`docker=true`)

Template-owned. The `Dockerfile`, `.dockerignore`, `compose.yaml`, `.env.example` and `.hadolint.yaml` are project-owned: change them freely; `copier update` leaves them alone.

Not offered when adopting (`adopt=true`): the files assume the sample crates (`crates/config`, the `app` binary). To add them to a project made with `docker=false`, run `copier copy --overwrite -d docker=true`: existing files are kept. `copier update -d docker=true` turns the CI job on but writes no files, and `just docker-check` says so.

## Try it
```sh
cp .env.example .env
mkdir -p secrets && printf 'my-token' > secrets/api_token && chmod 444 secrets/api_token
docker compose build && docker compose run --rm app
```
The log line says `api_token_set=true`: the app read `API_TOKEN_FILE=/run/secrets/api_token` as uid 65532.
On a host with SELinux enforcing (Fedora, RHEL), label the folder first or the read fails with `Permission denied`: `chcon -Rt container_file_t secrets`.

## What the files do, and why
- **Build cache.** cargo-chef builds the dependencies in their own layer, reused until `Cargo.toml` or `Cargo.lock` change. That helps wherever the layer is still there: on your machine, and in CI on GitHub's runners, where `cache-to: type=gha` keeps layers between runs but not the contents of `RUN --mount=type=cache` mounts ([Docker: cache management with GitHub Actions](https://docs.docker.com/build/ci/github-actions/cache/), [cargo-chef](https://github.com/LukeMathWalker/cargo-chef)). On a runner of your own (`RUNNER_HEAVY`) the `docker` job builds from nothing each time: pull requests run there as one user, and a cache one of them filled could end up in another's image. cargo-chef itself is the project's release binary, checked by hash. To move it, change the version and both hashes (`sha256.sum` on its release page); Dependabot does not.
- **One Rust, one Debian.** The builder image has the version in `rust-toolchain.toml`, so what ships is built with the compiler that ran the tests, and its Debian release is the runtime's. Dependabot moves the image and the toolchain in separate pull requests: `just docker-check` is red on each until you put both changes in one. It compares the official `rust` image, at any tag, with a numbered channel, and Debian releases when both images name one; `stable`, Alpine and `distroless/static` have nothing to compare. If you add the container files to an older project, move its `rust-toolchain.toml` to the Dockerfile's version.
- **Runtime image.** `gcr.io/distroless/cc-debian13:nonroot` holds glibc, libgcc, CA certificates and a non-root user. There is no shell or package manager ([distroless](https://github.com/GoogleContainerTools/distroless)). The builder's Debian release must match the runtime's (trixie = debian13) so the binary finds its glibc. If you need a shell to debug, use `debian:trixie-slim` with a `useradd` user, at the cost of a bigger image to scan.
- **Non-root.** `USER 65532:65532` is numeric, so `runAsNonRoot` style checks can verify it. Bind ports above 1024.
- **Signals and PID 1.** The entrypoint is exec form, so the binary gets SIGTERM itself. `init: true` in compose (or `docker run --init`) puts Docker's tini in front to forward signals and reap orphaned children ([docker run --init](https://docs.docker.com/reference/cli/docker/container/run/), [compose `init`](https://docs.docker.com/reference/compose-file/services/#init)). A long-running service still has to handle SIGTERM and shut down cleanly.
- **Healthcheck.** Distroless has no shell or curl, so a `HEALTHCHECK` must run your own binary (for example `CMD ["/usr/local/bin/app", "healthcheck"]`). Otherwise leave the probe to the orchestrator.
- **Digest pinning.** Every `FROM` is `image:tag@sha256:...`: the tag is for reading, the digest is what gets pulled. Dependabot's `docker` entry proposes updates weekly. If `compose.yaml` pulls an image of its own (a database, say), pin it the same way and add a `docker-compose` entry to `.github/dependabot.yml` ([Dependabot ecosystems](https://docs.github.com/en/code-security/reference/supply-chain-security/supported-ecosystems-and-repositories)). To refresh a digest by hand: `docker buildx imagetools inspect <image:tag>`.
- **Secrets.** Compose mounts a secret file at `/run/secrets/<name>` and the config crate reads `NAME_FILE`. The value never sits in `compose.yaml`, `.env` or the image ([Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)). The file keeps its host owner and mode, so make it readable by uid 65532. `.env` and `secrets/` are git-ignored.
- **Secrets the build needs** (a private registry's token, a private URL): `RUN --mount=type=secret,id=name,env=NAME`, never `ARG` or `ENV`, which stay readable in the image's history and in its provenance ([Docker: build secrets](https://docs.docker.com/build/building/secrets/)).
- **Build context.** `.dockerignore` is an allowlist (`Cargo.toml`, `Cargo.lock`, `crates/`, `.cargo/`), so `.git`, `.env`, `secrets/` and `target/` never reach the build. A `.env` inside `crates/` and `.cargo/credentials.toml` are refused too. Add folders here when you add a root package or a `build.rs` input.

## Checks
- `just docker-check` (part of `just check`) checks four things:
  - the Rust image has the version in `rust-toolchain.toml`, and the builder and the runtime are the same Debian release;
  - every `${VAR}` in `compose.yaml` is in `.env.example`, and the reverse;
  - every variable set for the container (compose `environment:`, Dockerfile `ENV`) is one the config crate reads (`config::VARS`, or `NAME_FILE` of one);
  - `.env` and `secrets/` are ignored.

  Runtime variables that are not the app's own go in `OTHER` in `.config/scripts/docker-check.sh`.
- `just hadolint` lints the Dockerfile ([hadolint](https://github.com/hadolint/hadolint)).
- CI (the `docker` job in the starter's reusable workflow) runs:
  - hadolint and the env check;
  - an image build, with the `gha` cache on GitHub's runners;
  - `docker compose run` with a real secret file;
  - a Grype scan that fails on a high or critical vulnerability with a fix available ([anchore/scan-action](https://github.com/anchore/scan-action)). Grype is used because Trivy's GitHub Action had its tags hijacked in March 2026 ([GHSA-69fq-xp46-6x23](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23)). Every action is pinned to a commit SHA.

## Publishing
CI builds the image but does not push it. When you add a push job, sign in to your registry and build with `push: true`, `sbom: true` and `provenance: mode=max` (docker/build-push-action). The SBOM and provenance are attached as attestations, and only a pushed image carries them ([Docker: attestations in GitHub Actions](https://docs.docker.com/build/ci/github-actions/attestations/)).
