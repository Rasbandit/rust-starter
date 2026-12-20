# Settings and secrets

Template-owned. How the app gets its settings, and how each person supplies their own secrets.

## How a value reaches the app
`crates/config` reads every setting from an environment variable `NAME`, or from the file `NAME_FILE` points to. Nothing else reads the environment.

1. **Plain environment variables** always work, with nothing installed: `API_TOKEN=... cargo run`. CI uses only these (no account, no Varlock).
2. **Mounted secret files** (`NAME_FILE=/run/secrets/name`) are for production: Docker and Kubernetes secrets, systemd credentials. One trailing newline is dropped. Setting both `NAME` and `NAME_FILE` is an error.
3. **Varlock** (optional, for development): `just run` loads `.env.schema` and your own `.env.local`, checks types, then starts `cargo run` with the values as environment variables. A variable already set in your shell wins over both files.

Secrets are `secrecy::SecretString` in `Config`: they print as `[REDACTED]` in logs and `Debug` output, and code reads them only through `expose_secret()`.

## The files
- `.env.schema` (committed, public): every variable, its type, a safe default, and `@sensitive` on secrets. Never a secret value: `just env-check` fails if a sensitive item has one. A test fails if it and `config::VARS` list different names.
- `.env.local` (git-ignored, yours alone): your values, or the command that fetches each one. `just env-check` fails if `.gitignore` stops ignoring it. Claude Code is denied reading it (`.claude/settings.json`).

## Onboarding a teammate
1. Install Varlock at the version `just run` names (`varlock_version` in `.config/starter.just`): `npm install -g varlock@1.26.0`, or the standalone binary from its GitHub release (verify the checksum). No account is needed. `just run` turns Varlock's anonymous telemetry off for its own runs; `varlock telemetry disable` turns it off everywhere.
2. Create `.env.local` and point each secret at a source you already use, for example:
   ```sh
   API_TOKEN=exec(`op read "op://Private/api-token/credential"`)   # 1Password CLI
   API_TOKEN=exec(`pass show project/api-token`)                    # pass
   API_TOKEN=exec(`secret-tool lookup service project key api-token`) # GNOME keyring
   ```
   A plain `API_TOKEN=value` line works too, but leaves the value on disk in clear text.
3. Get the values themselves from whoever owns them, through your password manager's sharing, never through chat, email, issues or commits.
4. `just run`. A missing or mistyped value stops it before the app starts. Another command takes the same values through `just varlock-run '' <command>` (or a `#tag` in place of `''` to pass only the variables tagged so).

**Varlock does not share values between teammates.** The schema is shared; each person's values and sources stay on their machine. Sharing happens in your password manager or secret store.

**`varlock run` still hands real values to the program.** The app, everything it starts, and any process that can read its environment (same user: `/proc/<pid>/environ`) sees them. Varlock redacts them from output piped to a file or another program, but not from a terminal, and not from what the app itself logs or sends. Treat a running dev process as holding the secrets.

## Removing a teammate
Deleting their access to the password manager is not enough: they may have copies. **Rotate every value they could read**: issue new tokens and keys at each provider, revoke the old ones, update the shared vault. Their `.env.local` holds only commands or values on their machine; there is nothing to delete from the repo.

## Never commit a real secret
- Not in `.env.schema`, not in code, tests, fixtures, docs, CI files or commit messages. gitleaks scans each commit (`lefthook`) and the history in CI (`just secrets`).
- Production secrets never go in this repo or in anyone's `.env.local`. Production gets them from its platform's secret store, mounted as files (`NAME_FILE`).
- **In a public repository a pushed secret is compromised the moment it is pushed**: bots scrape new commits within minutes. Deleting the commit, force-pushing or making the repo private does not help. Rotate the value first, then clean up.
