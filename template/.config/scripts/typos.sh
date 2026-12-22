#!/usr/bin/env bash
# Spelling, for the hooks: the files given, or the whole tree. Files _typos.toml excludes stay
# excluded when named. Without typos installed it warns and passes: CI checks anyway (`just typos`).
set -euo pipefail
if ! command -v typos >/dev/null; then
  echo "typos is not installed: spelling not checked here (CI still checks)" >&2
  exit 0
fi
typos --force-exclude "$@"
