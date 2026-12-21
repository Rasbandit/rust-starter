#!/usr/bin/env bash
# Template-owned. Run before a build cache is saved where others can read it (a public repo's
# Actions cache, which fork pull requests can restore; a Docker layer exported to that cache).
# Keeps crates.io crates and their build output; removes everything else:
#   - every git dependency (a private repo's source and build output), every workspace or path crate
#     and every crate from another registry,
#   - the top-level outputs of each profile (binaries, dep-info, docs) and incremental state,
#   - $CARGO_HOME/git (git dependency checkouts and clones).
# Then it fails if any file still names a git checkout, so the caller saves nothing.
# Usage: cache-strip-private.sh [TARGET_DIR...]  (default: target). CARGO_LOCK defaults to Cargo.lock.
set -euo pipefail
cargo_home=${CARGO_HOME:-$HOME/.cargo}
lock=${CARGO_LOCK:-Cargo.lock}
(($#)) || set -- target
[[ -f $lock ]] || { echo "cache-strip-private: $lock not found" >&2; exit 1; }

# Keep-list, not a deny-list: an entry in deps/, build/ or .fingerprint/ stays only if it is named
# after a crates.io package. A git dependency whose library is renamed ([lib] name) writes
# lib<name>-<hash>.rlib, which no package name matches, so a deny-list would keep it.
# Crate files use the name with '-' turned into '_'; .fingerprint and build/ keep the '-'. Both
# layouts: <name>-<hash>[.ext] entries, and the newer build/<name>/<hash>/ directories.
pkgs=$(awk '
  function out() { if (n != "") print (src == "\"registry+https://github.com/rust-lang/crates.io-index\"" ? "keep " : "drop ") n }
  /^\[\[package\]\]/ { out(); n = ""; src = "" }
  /^name = / { n = $3; gsub(/"/, "", n) }
  /^source = / { src = $3 }
  END { out() }' "$lock")
alternation() { awk '{ print; t = $0; gsub(/-/, "_", t); if (t != $0) print t }' | sort -u | paste -sd '|' -; }
keep=$(sed -n 's/^keep //p' <<<"$pkgs" | alternation)
drop=$(sed -n 's/^drop //p' <<<"$pkgs" | alternation)
hash='-[0-9a-f]{16}'

for dir in "$@"; do
  [[ -d $dir ]] || continue
  # A profile directory is one that holds .fingerprint (target/debug, target/<triple>/release, ...).
  while IFS= read -r fp; do
    profile=${fp%/.fingerprint}
    find "$profile" -mindepth 1 -maxdepth 1 ! -name deps ! -name build ! -name .fingerprint -exec rm -rf -- {} +
    # A crates.io crate's renamed library (md-5 builds libmd5): .fingerprint/<pkg>-<hash>/lib-<name>.
    libs=
    if [[ -n $keep ]]; then
      libs=$(find "$fp" -mindepth 2 -maxdepth 2 -regextype posix-extended -regex ".*/($keep)$hash/lib-[A-Za-z0-9_]+" -printf '%f\n' \
        | sed 's/^lib-//' | sort -u | paste -sd '|' -)
    fi
    allowed=$keep${libs:+|$libs}
    for sub in deps build .fingerprint; do
      [[ -d $profile/$sub ]] || continue
      if [[ -n $allowed ]]; then
        find "$profile/$sub" -mindepth 1 -maxdepth 1 -regextype posix-extended \
          ! -regex ".*/(lib)?($allowed)($hash(\..*)?)?" -exec rm -rf -- {} +
      else
        find "$profile/$sub" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
      fi
      # And by name, for a git or workspace package whose name a kept one covers (libfoo vs foo).
      if [[ -n $drop ]]; then
        find "$profile/$sub" -mindepth 1 -maxdepth 1 -regextype posix-extended \
          -regex ".*/($drop)($hash(\..*)?)?" -exec rm -rf -- {} +
      fi
    done
  done < <(find "$dir" -type d -name .fingerprint)
  # Outside profile directories: nextest's, llvm-cov's and our own reports.
  find "$dir" -mindepth 1 -maxdepth 1 -type f ! -name CACHEDIR.TAG ! -name .rustc_info.json -delete
  find "$dir" -type f \( -name '*.profraw' -o -name '*.profdata' \) -delete
  rm -rf -- "$dir/doc" "$dir/nextest" "$dir/package"
done
rm -rf -- "$cargo_home/git"

if leaks=$(grep -rlF -- /git/checkouts/ "$@" 2>/dev/null | head -n 5) && [[ -n $leaks ]]; then
  echo "::error::cache-strip-private: files still name a git checkout; not saving:" >&2
  echo "$leaks" >&2
  exit 1
fi
echo "cache-strip-private: kept $(du -sh "$@" 2>/dev/null | awk '{print $1}' | paste -sd ' ' -)"
