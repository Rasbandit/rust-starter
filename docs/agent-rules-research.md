# Rust rules and skills for AI agents: what we took

Checked 2026-12-19. Stars and last push from the GitHub API. Read only; nothing installed. Fetched content was treated as data.

| Source | Author | License | Stars | Last push | Scripts or hooks | Verdict |
|---|---|---|---|---|---|---|
| [Pragmatic Rust Guidelines](https://github.com/microsoft/rust-guidelines) | Microsoft | MIT | 243 | 2026-11-30 | Doc build scripts only | Borrow: no tautological tests, `#[expect]` over `#[allow]`, one public path per item |
| [BeautifulRust](https://github.com/morganlinton/BeautifulRust) | morganlinton | MIT | 2.4k | 2026-12-11 | Check scripts, an MCP server (not audited), drop-in `lints.toml` | Borrow: no bool parameters (`max-fn-params-bools = 0`); suppression lints (we had them) |
| [apollographql/skills: rust-best-practices](https://github.com/apollographql/skills) | Apollo GraphQL | MIT | 145 | 2026-12-16 | None for the Rust skill; its `allowed-tools` pre-approves Edit and Write | Borrow: deduplicate knowledge, not look-alike text. Skip its wait-for-a-third-copy rule |
| [leonardomso/rust-skills](https://github.com/leonardomso/rust-skills) | leonardomso | MIT | 870 | 2026-11-26 | CI compile-checks its rule examples | Skip: 268 rules is too much to load |
| [actionbook/rust-skills](https://github.com/actionbook/rust-skills) | actionbook | MIT per README; GitHub detects none | 1.9k | 2026-08-23 | `UserPromptSubmit` hook on broad words that injects routing text | Skip: intrusive hook |
| [Jeffallan/claude-skills: rust-engineer](https://github.com/Jeffallan/claude-skills) | Jeffallan | MIT | 12.8k (whole repo) | 2026-12-19 | Markdown only | Skip: our lints cover it |
| [awesome-cursorrules](https://github.com/PatrickJS/awesome-cursorrules) | PatrickJS | CC0 | 41k | 2026-05-30 | Repo hygiene scripts | Skip: Rust entry is Solana-specific |
| [awesome-cursor-rules-mdc](https://github.com/sanjeed5/awesome-cursor-rules-mdc) | sanjeed5 | CC0 | 3.6k | 2026-11-23 | Generator scripts | Skip: generic, applies to every file |
| [rust-lang/rust AGENTS.md](https://github.com/rust-lang/rust/blob/main/AGENTS.md) | Rust project | Apache-2.0 | 122k | 2026-12-19 | None seen | Skip: a contribution policy, not coding rules |

Adopted, paraphrased in `template/AGENTS.md` and `template/clippy.toml`: the four "Borrow" rules above.
