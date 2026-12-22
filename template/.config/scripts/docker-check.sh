#!/usr/bin/env bash
# The container files agree on versions and env names. The env names need compose.yaml.
# - Every official rust image in the Dockerfile has the version rust-toolchain.toml pins, so the image is
#   built with the compiler the tests ran with. A channel with no number (stable, nightly) pins none.
# - The Debian release it is built on is the one it runs on, so the binary finds the glibc it was linked
#   against. Alpine, distroless/static (no glibc) and any other image are not compared.
# - Every variable compose.yaml interpolates (${NAME} or $NAME) is in .env.example, and every
#   name in .env.example is used there: a missing one is silently empty, a stale one misleads.
# - Every variable set for the container (compose `environment:` keys, Dockerfile ENV) is one the
#   config crate reads: a `pub const NAME: &str = "NAME"` in $CONFIG_SRC (config::VARS), or the
#   NAME_FILE of one. A typo would otherwise be ignored at run time. Runtime variables that are
#   not the app's own go in OTHER.
# - .env and secrets/ are git-ignored.
set -euo pipefail
cd "$(dirname "$0")/../.."
# `copier update -d docker=true` turns the CI job on but writes no project-owned files.
if [[ ! -f Dockerfile ]] && grep -qsE '^[[:space:]]+docker: true' .github/workflows/rust-starter.yml; then
  echo "docker-check: the CI docker job is on but there is no Dockerfile: run copier copy --overwrite -d docker=true (existing files are kept)" >&2
  exit 1
fi
fail=0
problem() { echo "docker-check: $*" >&2; fail=1; }
# The image of every FROM, without its digest, a global ARG replaced by its default.
from_images() {
  awk '
    toupper($1) == "ARG" && !from {
      for (i = 2; i <= NF; i++) { eq = index($i, "="); v = substr($i, eq + 1); gsub(/["\047]/, "", v); if (eq) arg[substr($i, 1, eq - 1)] = v }
    }
    toupper($1) == "FROM" {
      from = 1
      i = 2; while ($i ~ /^--/) i++
      image = $i; n = 0 # n: an ARG that names itself must not loop
      while (n++ < 99 && match(image, /\$(\{[^}]*\}|[A-Za-z0-9_]+)/)) {
        name = substr(image, RSTART + 1, RLENGTH - 1); gsub(/[{}]/, "", name)
        d = index(name, ":-"); other = d ? substr(name, d + 2) : ""; if (d) name = substr(name, 1, d - 1)
        image = substr(image, 1, RSTART - 1) (arg[name] != "" ? arg[name] : other) substr(image, RSTART + RLENGTH)
      }
      sub(/@.*/, "", image); print image
    }' Dockerfile
}
# The Debian release an image tag names, as a number; nothing when it names none.
debian() {
  case $1 in
    *bullseye*) echo 11 ;; *bookworm*) echo 12 ;; *trixie*) echo 13 ;; *forky*) echo 14 ;;
    *) sed -nE 's/.*debian:?([0-9]+).*/\1/p' <<<"$1" ;;
  esac
}
if [[ -f Dockerfile ]]; then
  channel=$(sed -nE "s/^[[:space:]]*channel[[:space:]]*=[[:space:]]*[\"']([^\"']+)[\"'].*/\1/p" rust-toolchain.toml 2>/dev/null || true)
  pinned=$(grep -oE '^[0-9]+(\.[0-9]+)*' <<<"$channel" || true)
  images=$(from_images)
  runtime=$(tail -n1 <<<"$images")
  case $runtime in debian:* | */debian:* | *distroless/*-debian*) runs_on=$(debian "$runtime") ;; *) runs_on= ;; esac
  [[ $runtime != *distroless/static* ]] || runs_on=
  while read -r image; do
    [[ $image =~ ^(.*/)?rust(:(.*))?$ && $image != rustlang/* && $image != */rustlang/* ]] || continue
    tag=${BASH_REMATCH[3]}
    rust=$(grep -oE '^[0-9]+(\.[0-9]+)*' <<<"$tag" || true)
    if [[ -z $channel ]]; then
      problem "rust-toolchain.toml has no channel = \"1.2.3\" to compare the Dockerfile's $image with"
    elif [[ -n $pinned && -z $rust ]]; then
      problem "rust-toolchain.toml pins Rust $pinned, the Dockerfile's $image names no version: use rust:$pinned-..."
    # 1.100 and 1.100.1 agree: only the parts both name are compared.
    elif [[ -n $pinned && $rust. != "$pinned".* && $pinned. != "$rust".* ]]; then
      problem "rust-toolchain.toml pins Rust $pinned, the Dockerfile builds with $rust: move both in one pull request"
    fi
    built_on=$(debian "$tag")
    if [[ -n $built_on && -n $runs_on && $built_on != "$runs_on" ]]; then
      problem "the binary is built on Debian $built_on and runs on Debian $runs_on: move both images together"
    fi
  done <<<"$images"
fi
if [[ ! -f compose.yaml ]]; then exit "$fail"; fi
CONFIG_SRC=${CONFIG_SRC:-crates/config/src}
OTHER=" RUST_LOG RUST_BACKTRACE TZ SSL_CERT_FILE SSL_CERT_DIR "

# compose.yaml without comments: a `#` at the start or after a space, outside a quoted scalar
# (`"see #1 ${X}"` keeps ${X}). A quote opens a scalar only where one can start (after a space,
# `[`, `{` or `,`), so the apostrophe in `echo it's # note` is not one. $$ is a literal dollar.
yaml_code() {
  awk '{
    out = ""; q = ""; n = length($0)
    for (i = 1; i <= n; i++) {
      c = substr($0, i, 1); p = i > 1 ? substr($0, i - 1, 1) : " "
      if (q == "") {
        if (c == "#" && p ~ /[ \t]/) break
        if ((c == "\"" || c == "\047") && p ~ /[ \t[{,]/) q = c
      } else if (q == "\"" && c == "\\") { out = out c; i++; c = substr($0, i, 1) }
      else if (c == q) q = ""
      out = out c
    }
    if (out !~ /^[ \t]*$/ || n == 0) print out
  }' "$1" | sed -e 's/\$\$//g'
}
interpolated=$(yaml_code compose.yaml | grep -oE '\$\{?[A-Za-z_][A-Za-z0-9_]*' | sed -E 's/^\$\{?//' | sort -u || true)
example=$([[ -f .env.example ]] && sed -nE 's/^([A-Za-z_][A-Za-z0-9_]*)=.*/\1/p' .env.example | sort -u || true)
[[ -f .env.example ]] || problem "compose.yaml needs a .env.example listing the variables it uses"
for n in $interpolated; do
  grep -qx "$n" <<<"$example" || problem "compose.yaml uses \${$n}, which .env.example does not list"
done
for n in $example; do
  grep -qx "$n" <<<"$interpolated" || problem ".env.example lists $n, which compose.yaml never uses"
done

# Keys under each `environment:` block, map (`KEY: v`) or list (`- KEY=v`) form.
env_keys=$(yaml_code compose.yaml | awk '
  { match($0, /^ */); ind = RLENGTH }
  inenv && ind <= envind && $0 !~ /^[[:space:]]*$/ { inenv = 0 }
  inenv { k = $0; sub(/^[[:space:]]*(-[[:space:]]*)?/, "", k); sub(/[=:].*/, "", k); gsub(/["\047]/, "", k); if (k != "") print k; next }
  /^[[:space:]]*environment:[[:space:]]*$/ { inenv = 1; envind = ind; next }
  /^[[:space:]]*environment:/ { print "!inline" }')
grep -qx '!inline' <<<"$env_keys" && problem "write compose.yaml environment: as a block (one KEY: value per line)"
# Dockerfile ENV keys (KEY=value pairs, or the old `ENV KEY value`), continuation lines joined.
if [[ -f Dockerfile ]]; then
  # A Dockerfile comment is a whole line; a `#` later in a line is not one.
  env_keys+=$'\n'$(grep -vE '^[[:space:]]*#' Dockerfile | awk '
    { line = line $0 } /\\$/ { sub(/\\$/, " ", line); next }
    toupper(line) ~ /^[[:space:]]*ENV[[:space:]]/ {
      sub(/^[[:space:]]*[A-Za-z]+[[:space:]]+/, "", line)
      n = split(line, t, /[[:space:]]+/)
      if (t[1] !~ /=/) print t[1]
      else for (i = 1; i <= n; i++) if (t[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { sub(/=.*/, "", t[i]); print t[i] }
    }
    { line = "" }')
fi
if [[ -d $CONFIG_SRC ]]; then
  defined=$(cat "$CONFIG_SRC"/*.rs | sed -nE 's/.*pub const [A-Z0-9_]+: &str = "([A-Za-z_][A-Za-z0-9_]*)".*/\1/p' | sort -u)
  while read -r n; do
    [[ -z $n || $n == '!inline' || $OTHER == *" $n "* ]] && continue
    grep -qx "$n" <<<"$defined" || grep -qx "${n%_FILE}" <<<"$defined" \
      || problem "$n is set for the container but $CONFIG_SRC never reads it (add it to config::VARS, or to OTHER here)"
  done < <(sort -u <<<"$env_keys")
else
  problem "no $CONFIG_SRC to check the container's variables against (set CONFIG_SRC)"
fi

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  for f in .env secrets/x; do git check-ignore -q "$f" || problem ".gitignore must ignore $f (add .env and /secrets/)"; done
fi
exit "$fail"
