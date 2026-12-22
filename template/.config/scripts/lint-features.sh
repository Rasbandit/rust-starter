# shellcheck shell=bash
# Sourced from the project root by lint-changed.sh and debt.sh after `features=()`. Appends the
# project's `lint_features` (justfile; another variable when $features_var names it), split the way the shell of `just lint` splits it (quotes and
# all), or `--all-features` when `just`, ./justfile or the variable is missing. A justfile in a
# parent directory is never read.
lint_features=$(just --justfile justfile --evaluate "${features_var:-lint_features}" 2>/dev/null) || lint_features=--all-features
eval "features+=($lint_features)"
