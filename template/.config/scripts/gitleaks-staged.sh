#!/usr/bin/env bash
# Pre-commit secret scan of the staged changes. Without gitleaks installed it warns and passes:
# CI scans every pull request anyway (`just secrets`).
set -euo pipefail
if ! command -v gitleaks >/dev/null; then
  echo "gitleaks is not installed: secret scan skipped here (CI still scans)" >&2
  exit 0
fi
gitleaks git --pre-commit --staged --redact --no-banner
