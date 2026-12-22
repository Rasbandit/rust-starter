#!/usr/bin/env bash
# Template-owned. Run before a build cache is saved where others can read it (a public repo's
# Actions cache, which fork pull requests can restore; a Docker layer exported to that cache).
# Keeps crates.io crates and their build output; removes everything else:
#   - every git dependency (a private repo's source and build output), every workspace or path crate
#     and every crate from another registry,
#   - the top-level outputs of each profile (binaries, dep-info, docs) and incremental state,
#   - $CARGO_HOME/git (git dependency checkouts and clones), and other registries in $CARGO_HOME/registry.
# Then it fails if any file still names a git checkout or another registry's sources, so the caller saves nothing.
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
crates_io='^index\.crates\.io-[0-9a-f]+$' # not index.crates.io-mirror.example-<hash>, another host
[[ -f $lock ]] || { echo "cache-strip-private: $lock not found" >&2; exit 1; }

# Keep-list, not a deny-list: a compiled unit stays only if its own dep-info (rustc's .d file) says its
# first source is a crates.io package of this lockfile. Names prove nothing: any crate can set
# `[lib] name = "cfg_if"`. No dep-info, or one that names no such source: the unit goes.
# The one unit without dep-info is a build script's run (its output): it is named after its package,
# so it stays if every package of that name in the lockfile is kept. Without it cargo would run
# the script again and rebuild everything above it.
declare -A keep=() drop=() origin=()
while read -r verdict name version; do
  if [[ $verdict == keep ]]; then keep[$name]=1 keep["$name-$version"]=1; else drop[$name]=1; fi
done < <(awk -v git="$keep_git" '
  function kept() { return src == "\"registry+https://github.com/rust-lang/crates.io-index\"" || (git == "true" && src ~ /^"git\+/) }
  function out() { if (n != "") print (kept() ? "keep" : "drop"), n, v }
  /^\[\[/ { out(); n = src = v = "" }
  /^name = / { n = $3; gsub(/"/, "", n) }
  /^version = / { v = $3; gsub(/"/, "", v) }
  /^source = / { src = $3 }
  END { out() }' "$lock")

read_origins() { # PROFILE: origin[<.d file>]=good|bad, from the first source each names
  local source d re='/registry/src/index\.crates\.io-[0-9a-f]+/([^/]+)/'
  origin=()
  while IFS=$'\t' read -r d source; do
    origin[$d]=bad
    if [[ $source =~ $re && -n ${keep[${BASH_REMATCH[1]}]:-} ]]; then origin[$d]=good; fi
    if [[ $keep_git == true && $source == */git/checkouts/* ]]; then origin[$d]=good; fi
  done < <(find "$1" -mindepth 2 -maxdepth 5 -type f -name '*.d' -exec awk 'FNR == 1 { print FILENAME "\t" $2; nextfile }' {} +)
}
all_good() { # FILE...: at least one, and every one names a kept source
  local d
  [[ -e $1 ]] || return 1
  for d in "$@"; do [[ ${origin[$d]:-} == good ]] || return 1; done
}
kept_script_run() { # PACKAGE FINGERPRINT_DIR: a build script's run, of a name only kept packages have
  [[ -n ${keep[$1]:-} && -z ${drop[$1]:-} ]] && compgen -G "$2/run-build-script-*" >/dev/null
}
kept_unit() { # PROFILE PACKAGE HASH: a .fingerprint/ or build/ entry of the older layout
  local lib d dep_info=("$1/build/$2-$3"/*.d)
  if [[ ! -e ${dep_info[0]} ]]; then
    dep_info=()
    for lib in "$1/.fingerprint/$2-$3"/lib-*; do # a library can be renamed: md-5 builds libmd5
      lib=${lib##*/lib-} d=$1/deps/${lib%.json}-$3.d
      [[ ! -e $d ]] || dep_info+=("$d")
    done
  fi
  if ((${#dep_info[@]})); then all_good "${dep_info[@]}"; else kept_script_run "$2" "$1/.fingerprint/$2-$3"; fi
}
strip_profile() { # PROFILE
  local e unit base stem
  read_origins "$1"
  # Judged before anything goes: an entry's proof can lie in another directory.
  local gone=()
  for e in "$1"/deps/* "$1"/deps/.[!.]*; do
    base=${e##*/} stem=${base%%.*}
    case $base in *.rlib | *.rmeta | *.so | *.dylib | *.a) stem=${stem#lib} ;; esac # `c` writes libc-<hash>.rlib
    all_good "$1/deps/$stem.d" || gone+=("$e")
  done
  for e in "$1"/.fingerprint/* "$1"/.fingerprint/.[!.]* "$1"/build/* "$1"/build/.[!.]*; do
    base=${e##*/}
    if [[ $base =~ ^(.+)-([0-9a-f]{16})$ ]]; then
      kept_unit "$1" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" || gone+=("$e")
    elif [[ $e == "$1"/build/* && -d $e && ! -L $e ]]; then # the newer layout: build/<package>/<hash>/
      for unit in "$e"/* "$e"/.[!.]*; do
        # A script's run can hold .d files of C code: only a unit that is none is judged by them.
        if compgen -G "$unit/fingerprint/run-build-script-*" >/dev/null; then
          kept_script_run "$base" "$unit/fingerprint" || gone+=("$unit")
        else
          all_good "$unit"/out/*.d || gone+=("$unit")
        fi
      done
    else
      gone+=("$e")
    fi
  done
  ((${#gone[@]} == 0)) || printf '%s\0' "${gone[@]}" | xargs -0 rm -rf --
  [[ ! -d $1/build ]] || find "$1/build" -mindepth 1 -maxdepth 1 -type d -empty -delete
}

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
    strip_profile "$profile"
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
    [[ ! -e $d || ${d##*/} =~ $crates_io ]] || rm -rf -- "$d"
  done
fi

# grep -q stops at the first match; 1 is clean, and any other status (an unreadable file) fails.
# No target directory (every build gate skipped): no build output to leak, nothing to check.
((${#dirs[@]})) || { echo "cache-strip-private: no target directory among: $*; only the registry is saved"; exit 0; }
if [[ $keep_git == true ]]; then echo "cache-strip-private: git dependencies kept (KEEP_GIT_CRATES)"; exit 0; fi
# The second lock: whatever is left may name neither a git checkout nor another registry's sources.
leak='/git/checkouts/|/registry/src/(?!index\.crates\.io-[0-9a-f]+/)[^/\s]+/'
status=0
LC_ALL=C grep -raqP -- "$leak" "${dirs[@]}" || status=$?
if ((status != 1)); then
  echo "::error::cache-strip-private: files still name a git checkout or another registry, or a file could not be read; not saving:" >&2
  LC_ALL=C grep -ralP -- "$leak" "${dirs[@]}" 2>&1 | head -n 5 >&2 || true
  exit 1
fi
echo "cache-strip-private: kept $(du -sh "${dirs[@]}" 2>/dev/null | awk '{print $1}' | paste -sd ' ' -)"
