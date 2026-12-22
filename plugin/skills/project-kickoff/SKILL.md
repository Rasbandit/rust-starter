---
name: project-kickoff
description: Interview the owner about a new Rust project, then write its brief, first crates and shared-module rows. Use first on a freshly generated project.
---

## Interview

Ask with AskUserQuestion, 2 to 4 questions per round, each with suggested answers. Wait for the answers before the next round. Skip what is known; follow up on vague answers. The owner may not write Rust: explain choices in plain words.

1. Purpose: what it does, who uses it, what "working" looks like.
2. Shape: binary, library, server, CLI; where it runs; what it talks to (files, HTTP, database).
3. Limits: speed, memory, platforms, the oldest Rust it must build with (`rust-version`).
4. Libraries the owner already wants or rules out.
5. What is out of scope for now.

## Write

1. `docs/brief.md`: purpose, users, shape, limits, out of scope, open questions. Under 40 lines. Project rules go under "Project rules" in `AGENTS.md`. Replace the "Not written yet" line.
2. One crate per responsibility under `crates/`. For each library that only one crate should touch, run the `new-module` skill (wrapper crate, row, ban, `deny.toml` wrapper).
3. Set `rust-version` in `Cargo.toml` if the answer differs.
4. If it stores data in a database server, run the `test-database` skill before the first query.
5. Run `just check`, commit (`feat: kickoff`), and show the owner the brief.
