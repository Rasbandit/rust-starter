#!/usr/bin/env bash
# Template-owned. Run before a build cache is saved where others can read it (a public repo's
# Actions cache, which fork pull requests can restore; a Docker layer exported to that cache).
# Keeps crates.io crates and their build output; removes everything else:
#   - every git dependency (a private repo's source and build output), every workspace or path crate
#     and every crate from another registry,
#   - the top-level outputs of each profile (binaries, dep-info, docs) and incremental state,
#   - $CARGO_HOME/git (git dependency checkouts and clones), and other registries in $CARGO_HOME/registry.
# Then it fails if any file still names a git checkout, so the caller saves nothing.
# KEEP_GIT_CRATES=true (a private repo, whose caches only its own people can read) keeps the git
# dependencies too: only workspace crates, other registries, outputs and reports go.
# Usage: cache-strip-private.sh [TARGET_DIR...]  (default: target). CARGO_LOCK defaults to Cargo.lock.
set -euo pipefail
# By hand on a laptop, the default would delete the developer's ~/.cargo/git (private checkouts).
keep_git=${KEEP_GIT_CRATES:-false}
if [[ $keep_git != true && -z ${CARGO_HOME:-} && ${CI:-} != true ]]; then
  echo "cache-strip-private: outside CI, set CARGO_HOME to the cargo home to strip (it deletes its git/)" >&2
  exit 1
fi
cargo_home=${CARGO_HOME:-$HOME/.cargo}
lock=${CARGO_LOCK:-Cargo.lock}
(($#)) || set -- target
[[ -f $lock ]] || { echo "cache-strip-private: $lock not found" >&2; exit 1; }

# Keep-list, not a deny-list: an entry in deps/, build/ or .fingerprint/ stays only if it is named
# after a crates.io package. A git dependency whose library is renamed ([lib] name) writes
# lib<name>-<hash>.rlib, which no package name matches, so a deny-list would keep it.
# Crate files use the name with '-' turned into '_'; .fingerprint and build/ keep the '-'. Both
# layouts: <name>-<hash>[.ext] entries, and the newer build/<name>/<hash>/ directories.
pkgs=$(awk -v git="$keep_git" '
  function kept() { return src == "\"registry+https://github.com/rust-lang/crates.io-index\"" || (git == "true" && src ~ /^"git\+/) }
  function out() { if (n != "") print (kept() ? "keep " : "drop ") n }
  /^\[\[package\]\]/ { out(); n = ""; src = "" }
  /^name = / { n = $3; gsub(/"/, "", n) }
  /^source = / { src = $3 }
  END { out() }' "$lock")
alternation() { awk '{ print; t = $0; gsub(/-/, "_", t); if (t != $0) print t }' | sort -u | paste -sd '|' -; }
keep=$(sed -n 's/^keep //p' <<<"$pkgs" | alternation)
drop=$(sed -n 's/^drop //p' <<<"$pkgs" | alternation)
hash='-[0-9a-f]{16}'
# Where the sources of a crate that stays live, as its dep-info names them.
sources='/registry/src/index\\.crates\\.io-'
[[ $keep_git != true ]] || sources+='|/git/checkouts/'

prune_others() { # DIR: remove what under DIR is neither a profile nor an ancestor of one
  local e
  for e in "$1"/* "$1"/.[!.]* "$1"/..?*; do
    [[ -e $e || -L $e ]] || continue
    if grep -qxF -- "$e" <<<"$profiles"; then continue; fi
    if grep -qxF -- "$e" <<<"$ancestors"; then prune_others "$e"; continue; fi
    if [[ $1 == "$dir" ]]; then case ${e##*/} in CACHEDIR.TAG | .rustc_info.json) continue ;; esac; fi
    rm -rf -- "$e"
  done
}

dirs=()
for dir in "$@"; do
  dir=${dir%/}
  if [[ ! -e $dir && ! -L $dir ]]; then continue; fi
  [[ -d $dir && ! -L $dir ]] || { echo "cache-strip-private: $dir is not a directory" >&2; exit 1; }
  dirs+=("$dir")
  # Rendered docs (target/doc, target/<triple>/doc, llvm-cov's) name no checkout, so the leak check
  # below cannot see them; and a module path can mimic a profile's layout inside them.
  find "$dir" -maxdepth 3 -type d -name doc -prune -exec rm -rf -- {} +
  # A profile directory (target/debug, target/<triple>/release, target/llvm-cov-target/debug, ...)
  # holds .fingerprint/, or in the newer build-dir layout build/<pkg>/<hash>/fingerprint/. Any other
  # directory named deps or build is not one, and goes with the rest below.
  profiles=$(find "$dir" -type d \( -name deps -o -name build -o -name .fingerprint \) -prune -printf '%h\n' | sort -u \
    | while IFS= read -r p; do
        [[ $p == */doc/* ]] && continue
        if [[ -d $p/.fingerprint ]] || compgen -G "$p/build/*/*/fingerprint" >/dev/null; then echo "$p"; fi
      done)
  while IFS= read -r profile; do
    [[ -n $profile ]] || continue
    find "$profile" -mindepth 1 -maxdepth 1 ! -name deps ! -name build ! -name .fingerprint -exec rm -rf -- {} +
    # A crates.io crate's renamed library (md-5 builds libmd5): .fingerprint/<pkg>-<hash>/lib-<name>,
    # or build/<pkg>/<hash>/fingerprint/lib-<name> in the newer layout.
    libs=
    if [[ -n $keep ]]; then
      libs=$(find "$profile" -mindepth 3 -maxdepth 4 -regextype posix-extended \
        -regex ".*/(\.fingerprint/($keep)$hash|build/($keep)/[0-9a-f]{16}/fingerprint)/lib-[A-Za-z0-9_]+" -printf '%f\n' \
        | sed 's/^lib-//' | sort -u | paste -sd '|' -)
    fi
    allowed=$keep${libs:+|$libs}
    # Units whose dep-info says their first source is a kept crate's: a workspace crate can share its
    # name with a crates.io one (our `log` and theirs), and only this tells the two apart.
    # Both layouts: deps/<name>-<hash>.d and build/<pkg>/<hash>/out/<name>-<hash>.d.
    proven=$(find "$profile" -mindepth 2 -maxdepth 5 -name '*.d' -exec awk -v re="$sources" '
      FNR == 1 { if ($2 ~ re && match(FILENAME, /-[0-9a-f]+\.d$/)) print substr(FILENAME, RSTART, RLENGTH - 2); nextfile }' {} + | sort -u)
    for sub in deps build .fingerprint; do
      [[ -d $profile/$sub ]] || continue
      if [[ -n $allowed ]]; then
        find "$profile/$sub" -mindepth 1 -maxdepth 1 -regextype posix-extended \
          ! -regex ".*/(lib)?($allowed)($hash(\..*)?)?" -exec rm -rf -- {} +
      else
        find "$profile/$sub" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
      fi
      # And by name, for a git or workspace package whose name a kept one covers: crate `c` writes
      # deps/libc-<hash>.rlib, which crates.io `libc` would keep. The lib prefix only in deps/, where
      # library files live; .fingerprint/libc-<hash> is crates.io libc's own.
      if [[ -n $drop ]]; then
        prefix=; [[ $sub == deps ]] && prefix='(lib)?'
        find "$profile/$sub" -mindepth 1 -maxdepth 1 -regextype posix-extended \
          -regex ".*/$prefix($drop)($hash(\..*)?)?" -print \
          | { if [[ -n $proven ]]; then grep -vF -- "$proven" || true; else cat; fi; } \
          | while IFS= read -r e; do
              # build/<pkg>/ of the newer layout holds a directory per hash: judge each.
              if [[ -n $proven && $sub == build && $e =~ /($drop)$ ]]; then
                find "$e" -mindepth 1 -maxdepth 1 | while IFS= read -r unit; do
                  grep -qxF -- "-${unit##*/}" <<<"$proven" || rm -rf -- "$unit"
                done
                rmdir -- "$e" 2>/dev/null || true # empty: none was a kept crate's
              else
                rm -rf -- "$e"
              fi
            done
      fi
    done
  done <<<"$profiles"
  # Everything that is neither a profile nor on the way to one (nextest's and llvm-cov's reports,
  # docs, packages, our own files) goes, except cargo's two markers at the top.
  ancestors=$(while IFS= read -r p; do
    p=${p%/*}
    while [[ -n $p && $p != "$dir" && $p == "$dir"/* ]]; do echo "$p"; p=${p%/*}; done
  done <<<"$profiles" | sort -u)
  prune_others "$dir"
  find "$dir" -type f \( -name '*.profraw' -o -name '*.profdata' \) -delete
done
if [[ $keep_git != true ]]; then
  rm -rf -- "$cargo_home/git"
  # Another registry's index and crate files (their sources): registry/{index,cache,src}/<host>-<hash>.
  for d in "$cargo_home"/registry/*/*; do
    [[ ! -e $d || ${d##*/} == index.crates.io-* ]] || rm -rf -- "$d"
  done
fi

# grep -q stops at the first match; 1 is clean, and any other status (an unreadable file) fails.
# No target directory (every build gate skipped): no build output to leak, nothing to check.
((${#dirs[@]})) || { echo "cache-strip-private: no target directory among: $*; only the registry is saved"; exit 0; }
if [[ $keep_git == true ]]; then echo "cache-strip-private: git dependencies kept (KEEP_GIT_CRATES)"; exit 0; fi
status=0
grep -rqF -- /git/checkouts/ "${dirs[@]}" || status=$?
if ((status != 1)); then
  echo "::error::cache-strip-private: files still name a git checkout, or a file could not be read; not saving:" >&2
  grep -rlF -- /git/checkouts/ "${dirs[@]}" 2>&1 | head -n 5 >&2 || true
  exit 1
fi
echo "cache-strip-private: kept $(du -sh "${dirs[@]}" 2>/dev/null | awk '{print $1}' | paste -sd ' ' -)"
