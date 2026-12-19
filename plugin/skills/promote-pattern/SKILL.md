---
name: promote-pattern
description: Turn a repeated correction or a proven module into a rule every project gets. Use when the owner corrects the same thing twice or a module proves useful beyond one project.
---

Work in the starter repo (`_src_path` in `.copier-answers.yml`), on a branch.

Pick the first form that fits:

1. Lint or ban: `template/.config/lints.toml`, or a ban in `template/clippy.toml` (new projects only; tell existing projects to add it).
2. Gate: a recipe in `template/.config/starter.just` and a job in `.github/workflows/rust-ci.yml`.
3. Hook: a script in `template/.config/scripts/` called from `template/lefthook.yml`, or `template/.claude/settings.json.jinja` (project-owned once written: tell existing projects to merge it).
4. Skill: `plugin/skills/`.
5. One line in `template/docs/starter/rules.md`.

Deduplicate knowledge, not look-alike text: promote only what encodes the same decision.

Add a bad example and a clean one to `check.sh` so it proves the rule. Add a line under "Unreleased" in `CHANGELOG.md`. Run `./check.sh`. After the merge, update each project: `uvx copier update`, then `just lints && just check`.
