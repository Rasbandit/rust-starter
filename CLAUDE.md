# Starter rules (this repo)

- `template/` is the copier template. `check.sh` renders it into a temp dir and runs every gate there.
- Run `./check.sh` before calling a change done.
- A lesson learned in a project lands here as, in order of preference: a lint or ban, a CI step, a hook, one line in `template/AGENTS.md`.
- Add a line under "Unreleased" in `CHANGELOG.md` for each change.
