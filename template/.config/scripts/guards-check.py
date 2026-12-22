"""Did this project loosen what checks it? CI runs this from a fresh render of the starter at the
project's own `_commit`, never from the project's copy, so a pull request cannot edit the judge.

Usage: guards-check.py PROJECT RENDER [BASE]
BASE is the git ref a pull request goes into; without it only the first two are checked:
- a template-owned file differs from the render
- a gate's recipe was replaced by one that cannot fail
- a new `allow` in lints.toml, or a new advisory ignore in deny.toml, has no reason
- a debt count in lints.toml rose
guards.toml (project-owned) lists what may differ, each with a reason. Standard library only.
"""

import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path

OWNED = [".config/**/*", "docs/starter/*", ".claude/hooks/*", ".github/workflows/rust-starter*.yml"]
PROJECT_OWNED = {".config/nextest.toml"}
MAY_BE_DELETED = {".github/workflows/rust-starter-nightly.yml"}  # the `nightly` question
USES = re.compile(r"^\s*uses:.*$", re.M)
CANNOT_FAIL = re.compile(r"^(true|:|exit( 0)?|(echo|printf)\b[^;&|]*)$|\|\|\s*(true|:|exit 0)$")
ALLOW = re.compile(
    r'^([a-z][\w.-]*)\s*=\s*(?:"allow"|\{[^}]*level\s*=\s*"allow"[^}]*\})\s*(?:#\s*(.*?))?\s*$', re.M
)


def main(project, render, base):
    problems = []
    guards = tomllib.loads(read(project / "guards.toml") or "")
    for table, entries in guards.items():
        if table not in ("files", "recipes") or not isinstance(entries, dict):
            problems.append(f"guards.toml: unknown table [{table}]; use [files] and [recipes]")
            continue
        for name, reason in entries.items():
            if not has_reason(reason):
                problems.append(f'guards.toml: "{name}" needs a reason in words')
    files = guards.get("files", {})
    recipes = guards.get("recipes", {})
    problems += template_files(project, render, files)
    problems += dead_gates(project, render, recipes)
    if base:
        problems += new_allows(project, render, base)
        problems += new_ignores(project, base)
    for problem in problems:
        print(f"guards: {problem}", file=sys.stderr)
    return 1 if problems else 0


def read(path):
    return path.read_text(encoding="utf-8") if path.is_file() else None


def at(project, ref, path):
    """The file at a git ref, or None."""
    out = subprocess.run(
        ["git", "-C", project, "show", f"{ref}:{path}"], capture_output=True, text=True, check=False
    )
    return out.stdout if out.returncode == 0 else None


def has_reason(text):
    return isinstance(text, str) and len(re.findall(r"[A-Za-z]{2,}", text)) >= 2


def template_files(project, render, listed):
    for want in sorted({p for glob in OWNED for p in render.glob(glob) if p.is_file()}):
        name = str(want.relative_to(render))
        have = project / name
        if name in PROJECT_OWNED or (name in MAY_BE_DELETED and not have.exists()):
            continue
        if have.is_file() and not have.is_symlink() and have.read_bytes() == want.read_bytes():
            continue
        # Even a listed workflow calls the starter's jobs at the commit the project was rendered from.
        if name.endswith(".yml") and "rust-starter" in name and have.is_file():
            if USES.findall(read(have)) != USES.findall(read(want)):
                yield f"{name}: its `uses:` line must stay {USES.findall(read(want))[0].strip()}"
                continue
        if name not in listed:
            yield (
                f"{name} is template-owned and {'differs from the starter' if have.exists() else 'is missing'}. "
                "Make the change in the starter, or put the setting in your own file (lints.toml, "
                "deny.toml, justfile, lefthook.yml). `uvx copier update` restores the file. If it "
                f'must differ here, add to guards.toml, under [files]: "{name}" = "<why>"'
            )


def dead_gates(project, render, listed):
    loop = re.search(r"^\s*for gate in ([\w -]+); do", read(render / ".config/starter.just"), re.M)
    dump = subprocess.run(
        ["just", "--justfile", project / "justfile", "--dump", "--dump-format", "json"],
        capture_output=True, text=True, check=False,
    )
    if dump.returncode != 0:
        yield f"justfile cannot be read: {dump.stderr.strip()}"
        return
    recipes = json.loads(dump.stdout)["recipes"]
    for gate in ["check", "cover", "msrv", *loop[1].split()]:
        if gate in listed:
            continue
        recipe = recipes.get(gate)
        if recipe is None:
            yield f"the recipe `{gate}` is gone; import '.config/starter.just' in justfile"
        elif not recipe["dependencies"] and all(map(cannot_fail, recipe["body"])):
            yield (
                f"your recipe `{gate}` replaces the starter's gate with one that cannot fail. Remove "
                f'it, or add to guards.toml, under [recipes]: {gate} = "<why>"'
            )


def cannot_fail(line):
    text = "".join(part if isinstance(part, str) else "X" for part in line).strip()
    if text.startswith(("#", "set -")) or not text:
        return True
    return text.lstrip("@").startswith("-") or bool(CANNOT_FAIL.search(text.lstrip("@").strip()))


def new_allows(project, render, base):
    before = at(project, base, "lints.toml")
    if before is None:  # the pull request that adopts the starter
        return
    old = dict(ALLOW.findall(before))
    known = at(project, base, ".config/lints.toml") or ""
    for lint, note in ALLOW.findall(read(project / "lints.toml") or ""):
        count = re.match(r"\d+", note)
        if lint in old:
            was = re.match(r"\d+", old[lint])
            if was and (count is None or int(count[0]) > int(was[0])):
                yield f"lints.toml: {lint} had {was[0]} hits and now says '{note}'. Debt only goes down: fix the new ones"
            continue
        # `just debt` after an update: a lint the starter has only now switched on.
        key = re.compile(rf"^{re.escape(lint)}\s*=", re.M)
        if count and key.search(read(render / ".config/lints.toml")) and not key.search(known):
            continue
        if not has_reason(note):
            yield f'lints.toml: new {lint} = "allow" needs a reason in its comment: # {count[0] + " " if count else ""}<why>'


def new_ignores(project, base):
    before = at(project, base, "deny.toml")
    if before is None:
        return
    old = {ignored(entry)[0] for entry in ignores(before)}
    for entry in ignores(read(project / "deny.toml") or ""):
        name, reason = ignored(entry)
        if name not in old and not has_reason(reason):
            yield f'deny.toml: the new ignore of {name} needs a reason: {{ id = "{name}", reason = "<why>" }}'


def ignores(text):
    return tomllib.loads(text).get("advisories", {}).get("ignore", [])


def ignored(entry):
    if isinstance(entry, str):
        return entry, None
    return entry.get("id") or entry.get("crate") or "?", entry.get("reason")


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3] if len(sys.argv) > 3 else ""))
