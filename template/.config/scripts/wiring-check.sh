#!/usr/bin/env bash
# The project-owned files that must stay wired to the starter. copier never edits them, so a
# project rendered before they existed, or one adopting the starter, fixes them by hand:
# - justfile imports .config/starter.just (else `just check` runs stale or no starter gates)
# - AGENTS.md or CLAUDE.md links docs/starter/rules.md (else agents never read the rules)
# - .gitignore ignores .env.local and .env.*.local (each person's secrets live there)
# - lefthook.yml extends .config/lefthook.yml (else the starter's git hooks never run)
set -euo pipefail
cd "$(dirname "$0")/../.."
fail=0
problem() { echo "wiring: $*" >&2; fail=1; }
grep -qsE "^import [\"']\.config/starter\.just[\"']" justfile \
  || problem "justfile must contain: import '.config/starter.just' (see the starter's template/justfile)"
grep -qs 'docs/starter/rules.md' AGENTS.md CLAUDE.md \
  || problem "link docs/starter/rules.md from AGENTS.md (or import it in CLAUDE.md)"
for f in .env.local .env.production.local; do
  git check-ignore -q "$f" || problem ".gitignore must ignore $f (add .env.local and .env.*.local)"
done
grep -qsE '^[^#]*\.config/lefthook\.yml' lefthook.yml \
  || problem "lefthook.yml must extend .config/lefthook.yml (extends: [.config/lefthook.yml])"
exit "$fail"
