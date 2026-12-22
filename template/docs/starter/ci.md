# CI

Template-owned. The jobs live in the starter, at the commit this project was rendered from; `.github/workflows/rust-starter*.yml` call them. Your own CI goes in other workflow files.

## What runs
| Workflow | When | Jobs |
|---|---|---|
| `rust-starter.yml` | pull requests, pushes to main | `check` (every gate of `just check` but the tests), `test` (all tests, and the coverage floor on changed lines), `msrv`, `commits`, `secrets`, `guards`, and `docker` when turned on |
| `rust-starter-advisories.yml` | daily | new security advisories and yanked versions in `Cargo.lock` |
| `rust-starter-nightly.yml` (optional) | nightly | `fuzz`, `mutants` |

**Work is done when these are green on the pull request's last commit**, not when `just check` passed on your machine.

## Where it runs: `RUNNER_HEAVY` and `RUNNER_LIGHT`
Two repository variables hold runner labels as JSON. `just setup-repo` sets them; it prints the change and asks first.

| Variable | Jobs |
|---|---|
| `RUNNER_HEAVY` | `check`, `test`, `msrv`, `docker`, `fuzz`, `mutants` |
| `RUNNER_LIGHT` | `commits`, `secrets`, `guards`, `advisories` |

- Your own machine: `["self-hosted","heavy"]`. GitHub's: `"ubuntu-latest"`, with the quotes.
- **Not set, on a public repo:** `ubuntu-latest`, which is free there.
- **Not set, on a private repo:** the run fails at once and names the variable. No machine starts, so nothing is billed. To pay for GitHub's minutes, say so: set `"ubuntu-latest"`.
- A pull request from a fork always runs on `ubuntu-latest`, never on your machine.
- Use the same expression in your own workflows; copy `runs-on` from the starter's `rust-ci.yml`.

On your own machine, jobs use the tools it has and download the missing ones. If it has a command `sr-target`, that must link `./target` to a directory that outlives the job and give unchanged files their old time; without it each job builds from nothing. GitHub's cache is used there only for the fuzz corpus.

## Merging
GitHub can require green checks on public repos and on paid plans; `.config/scripts/require-checks.sh OWNER/REPO` turns that on for a new repo. **For a private repo on a free plan GitHub offers no such rule: nothing stops a red merge.** Look at the checks before you merge.

## `guards`: a pull request cannot quietly loosen its own checks
The job renders the starter at `_commit` (`.copier-answers.yml`) and fails when:
- a template-owned file differs. Change it in the starter, or put the setting in your own file (`lints.toml`, `deny.toml`, `justfile`, `lefthook.yml`);
- your recipe replaces a gate with one that cannot fail;
- `lints.toml` has a new `allow`, or `deny.toml` a new advisory ignore, with no reason;
- a debt count in `lints.toml` rose.

When a file must differ, or a gate really does not apply, say why in `guards.toml`.

## A private git dependency
Set the repository variable `PRIVATE_GIT_URL` (`https://github.com/<owner>/<repo>`) and the secret `PRIVATE_GIT_KEY` (a read-only deploy key) for the scheduled workflows. `rust-starter.yml` takes the same two as `private_git_url` and `private_git_key`; add them there and list the file in `guards.toml`. Dependabot's pull requests read Dependabot secrets, not Actions secrets: store the key there too.

## Docs-only pull requests
A pull request that changes only `*.md`, `docs/` and `LICENSE` builds nothing. If a test or `include_str!` reads one of those files, narrow the `docs-only` input in `rust-starter.yml`, or a change to it goes in untested.
