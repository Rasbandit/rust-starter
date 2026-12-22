---
name: test-database
description: Add a database to the project, or fix tests that share one. Covers one database per test, migrations and how CI gets a server. Use before writing the first query, and when database tests are slow, time out or affect each other.
---

Examples use Postgres and `sqlx`; the rules hold for any server.

1. **One crate owns the database** (`crates/db`): pool, queries, migrations. Run the `new-module` skill for it and add `sqlx` to `deny.toml` with that crate as its wrapper.
2. **One database per test**, not one shared database and not one schema per test. Migrations take a lock on the whole database, so tests that share one migrate one after another, and on a busy machine the last ones hit their timeout. The helper, behind a `db-tests` feature:
   ```rust
   /// A new, empty database on the server at `url`; returns its URL.
   pub async fn new_database(url: &str) -> Result<String, Error> {
       static NEXT: AtomicU32 = AtomicU32::new(0);
       let number = NEXT.fetch_add(1, Ordering::Relaxed);
       // The time, because process ids come round again on a server that is kept.
       let nanos = SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos();
       let name = format!("test_{}_{number}_{nanos}", std::process::id());
       let mut admin = PgConnection::connect(url).await?;
       // Digits and letters from above, never input.
       sqlx::raw_sql(AssertSqlSafe(format!("CREATE DATABASE {name}"))).execute(&mut admin).await?;
       let mut own = Url::parse(url)?;
       own.set_path(&name);
       Ok(own.into())
   }
   ```
   Each test calls it, then migrates its own database.
3. **A missing server fails the test; it never skips.** A skipped test looks green. Keep these tests behind the feature, so `cargo test` works without a server, and set `test_features` in `justfile` to what works everywhere. A `test-db` recipe starts a throwaway server (`docker run --rm`, a port the system picks, `fsync=off`) and runs them.
4. **CI must run them**: override `cover` in `justfile` so its `cargo llvm-cov nextest` runs with `--features db-tests` against that server. Otherwise the coverage floor counts every query as untested. List `cover` in `guards.toml`, with the reason.
5. **Migrations only go forward.** Never edit one that is on main: databases that ran it refuse to start on the changed checksum. During a deploy the old program runs against the new schema, so add first, and remove in a later release.
6. **Limits in the pool**: `statement_timeout`, `lock_timeout` and a cap on connections, from `crates/config`.
7. Prove it: run the tests twice at once on one server. Both runs pass.
