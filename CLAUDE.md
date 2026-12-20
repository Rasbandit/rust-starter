# Starter rules (this repo)

- `template/` is the copier template; `plugin/` holds the Claude Code skills; `.github/workflows/rust-ci.yml` is the CI every project calls.
- `./check.sh` renders the template into a temp dir, runs every gate there, and proves each gate rejects a bad example. Run it before calling a change done.
- A new gate needs a bad example in `check.sh` with the reason it must fail.
- A lesson learned in a project lands here as, in order of preference: a lint or ban, a gate, a hook, a skill, one line in `template/docs/starter/rules.md`.
- Add a line under "Unreleased" in `CHANGELOG.md` for each change.
- Renaming or removing a template file: add its old path to the retired list in `copier.yml` `_exclude` and its old copy's blob id to `wiring-check.sh` (`check.sh` fails otherwise), or `copier update` deletes it in every project, even where the project made it its own.
