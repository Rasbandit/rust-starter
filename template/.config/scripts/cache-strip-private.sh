#!/usr/bin/env bash
# Template-owned. Run before a build cache is saved where others can read it (a public repo's
# Actions cache, which fork pull requests can restore; a Docker layer exported to that cache).
# Keeps the registry's crates and their build output; removes what is not third-party:
#   - every git dependency (a private repo's source and build output) and every workspace crate,
#   - the top-level outputs of each profile (binaries, dep-info, docs) and incremental state,
#   - $CARGO_HOME/git (git dependency checkouts and clones).
# Then it fails if any file still names a git checkout, so the caller saves nothing.
# Usage: cache-strip-private.sh [TARGET_DIR...]  (default: target). CARGO_LOCK defaults to Cargo.lock.
set -euo pipefail
cargo_home=${CARGO_HOME:-$HOME/.cargo}
lock=${CARGO_LOCK:-Cargo.lock}
(($#)) || set -- target
[[ -f $lock ]] || { echo "cache-strip-private: $lock not found" >&2; exit 1; }

# Packages that are not from a registry: no `source` line (workspace, path) or a git+ source.
# Crate files use the name with '-' turned into '_'; .fingerprint and build/ keep the '-'. Both
# layouts: <name>-<hash>[.ext] entries, and the newer build/<name>/<hash>/ directories.
names=$(awk '
  /^\[\[package\]\]/ { if (n != "" && src !~ /^"registry\+/) print n; n = ""; src = "" }
  /^name = / { n = $3; gsub(/"/, "", n) }
  /^source = / { src = $3 }
  END { if (n != "" && src !~ /^"registry\+/) print n }' "$lock" \
  | awk '{ print; t = $0; gsub(/-/, "_", t); if (t != $0) print t }' | sort -u | paste -sd '|' -)

for dir in "$@"; do
  [[ -d $dir ]] || continue
  # A profile directory is one that holds .fingerprint (target/debug, target/<triple>/release, ...).
  while IFS= read -r fp; do
    profile=${fp%/.fingerprint}
    find "$profile" -mindepth 1 -maxdepth 1 ! -name deps ! -name build ! -name .fingerprint -exec rm -rf -- {} +
    if [[ -n $names ]]; then
      find "$profile/deps" "$profile/build" "$profile/.fingerprint" -mindepth 1 -maxdepth 1 \
        -regextype posix-extended -regex ".*/(lib)?($names)(-[0-9a-f]{16}(\..*)?)?" -exec rm -rf -- {} + 2>/dev/null || true
    fi
  done < <(find "$dir" -type d -name .fingerprint)
  # Outside profile directories: nextest's, llvm-cov's and our own reports.
  find "$dir" -mindepth 1 -maxdepth 1 -type f ! -name CACHEDIR.TAG ! -name .rustc_info.json -delete
  find "$dir" -type f -name '*.profraw' -delete
  rm -rf -- "$dir/doc" "$dir/nextest" "$dir/package"
done
rm -rf -- "$cargo_home/git"

if leaks=$(grep -rlF -- /git/checkouts/ "$@" 2>/dev/null | head -n 5) && [[ -n $leaks ]]; then
  echo "::error::cache-strip-private: files still name a git checkout; not saving:" >&2
  echo "$leaks" >&2
  exit 1
fi
echo "cache-strip-private: kept $(du -sh "$@" 2>/dev/null | awk '{print $1}' | paste -sd ' ' -)"
