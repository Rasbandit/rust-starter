#!/usr/bin/env bash
# .env.schema is committed and public: it names each variable and its type, never a secret value.
# Fails when a sensitive item has a value in .env.schema (marked @sensitive, or every item not
# marked @public or @sensitive=false while the header lacks @defaultSensitive=false). Decorators
# count above the item or after its value on the same line.
# Each person's values go in their own git-ignored .env.local (docs/starter/secrets.md).
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ -f .env.schema ]] || exit 0
bad=$(awk '
  BEGIN { header = 1; dflt = 1 }
  header && /^# *---/ { header = 0; deco = ""; next }
  header && /@defaultSensitive=false/ { dflt = 0 }
  /^#/ { deco = deco " " $0; next }
  /^[[:space:]]*$/ { if (!header) deco = ""; next }
  /^[A-Za-z_][A-Za-z0-9_]*=/ {
    header = 0
    key = $0; sub(/=.*/, "", key); val = $0; sub(/^[^=]*=/, "", val); sub(/[[:space:]]*(#.*)?$/, "", val)
    tail = $0; if (sub(/^[^#]*#/, "", tail)) deco = deco " " tail # decorators after the value
    sens = dflt
    if (deco ~ /@sensitive=false/ || deco ~ /@public/) sens = 0
    else if (deco ~ /@sensitive/) sens = 1
    if (sens && val != "") print key
    deco = ""
  }' .env.schema)
[[ -z $bad ]] || { echo ".env.schema: sensitive items must have no value there (use .env.local): $bad" >&2; exit 1; }
