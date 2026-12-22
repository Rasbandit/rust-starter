# /// script
# requires-python = ">=3.11"
# dependencies = ["pyyaml==6.0.3"]
# ///
"""Did this project loosen what checks it? CI runs this from a fresh render of the starter at the
project's own `_commit`, never from the project's copy, so a pull request cannot edit the judge.

Usage: guards-check.py PROJECT RENDER [BASE]
BASE is the git ref a pull request goes into; without it only the first two are checked:
- a template-owned file differs from the render
- a gate's recipe was replaced, SKIP_GATES turns gates off, or a `set` changes what runs every recipe
- a new `allow` in lints.toml, or a new advisory ignore in deny.toml, has no reason
- deny.toml's own [advisories] table stopped refusing yanked versions
- a debt count in lints.toml rose
guards.toml (project-owned) lists what may differ, each with a reason. A
listed workflow still calls the starter's jobs, at the same commit, when the template would.
"""

import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path

import yaml

OWNED = [".config/**/*", "docs/starter/*", ".claude/hooks/*", ".github/workflows/rust-starter*.yml"]
PROJECT_OWNED = {".config/nextest.toml"}
MAY_BE_DELETED = {".github/workflows/rust-starter-nightly.yml"}  # the `nightly` question
# `just` settings that change what every recipe runs in: `set shell := ["true"]` makes each gate pass.
RUNS_RECIPES = ["shell", "default_script", "working_directory", "no_cd", "dotenv_override"]


def main(project, render, base):
    problems = []
    guards = tomllib.loads(read(project / "guards.toml") or "")
    for table, entries in guards.items():
        if table not in ("files", "recipes", "settings") or not isinstance(entries, dict):
            problems.append(f"guards.toml: unknown table [{table}]; use [files], [recipes] and [settings]")
            continue
        for name, reason in entries.items():
            if not has_reason(reason):
                problems.append(f'guards.toml: "{name}" needs a reason in words')
    files = guards.get("files", {})
    recipes = guards.get("recipes", {})
    problems += template_files(project, render, files)
    problems += replaced_gates(project, render, recipes, guards.get("settings", {}))
    if base:
        # Where the branch left it: the base may have moved on since this run's merge commit.
        fork = subprocess.run(
            ["git", "-C", project, "merge-base", base, "HEAD"], capture_output=True, text=True, check=False
        )
        if fork.returncode != 0:
            sys.exit(f"guards: cannot compare with {base}: {fork.stderr.strip() or 'no common commit'}")
        base = fork.stdout.strip()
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
        ["git", "-C", project, "show", f"{ref}:./{path}"], capture_output=True, text=True, check=False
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
        if name.endswith(".yml") and "rust-starter" in name and have.is_file():
            lost = list(starter_jobs(read(have), read(want)))
            if lost:
                yield from (f"{name}: {problem}" for problem in lost)
                continue
        if name not in listed:
            yield (
                f"{name} is template-owned and {'differs from the starter' if have.exists() else 'is missing'}. "
                "Make the change in the starter, or put the setting in your own file (lints.toml, "
                "deny.toml, justfile, lefthook.yml). `uvx copier update` restores the file. If it "
                f'must differ here, add to guards.toml, under [files]: "{name}" = "<why>"'
            )


def starter_jobs(have, want):
    """What keeps the starter's jobs from running as the template runs them. A listed file may add
    jobs of its own, inputs, and a condition that depends on the run."""
    want = yaml.safe_load(want)
    try:
        have = yaml.safe_load(have)
        jobs = {name: job for name, job in have["jobs"].items() if isinstance(job, dict)}
    except (yaml.YAMLError, AttributeError, KeyError, TypeError):
        yield "cannot be read as a workflow"
        return
    calls = {name: job["uses"] for name, job in want["jobs"].items()}
    starters = tuple(uses.split("/.github/")[0].lower() + "/" for uses in calls.values())
    ours = {n: j["uses"] for n, j in jobs.items() if str(j.get("uses", "")).lower().startswith(starters)}
    if ours != calls:
        lines = "; ".join(f"job `{name}`, uses: {uses}" for name, uses in calls.items())
        yield f"its one call of the starter must stay as rendered ({lines})"
        return
    for name in calls:
        for job in sorted(needed(jobs, name)):
            if job in jobs and never_varies(jobs[job].get("if")):
                yield f"job `{job}` has a condition that does not depend on the run, so `{name}` may never run"
    # YAML 1.1 reads the key `on` as true.
    had, has = want[True], have.get(True, have.get("on"))
    has = has if isinstance(has, dict) else dict.fromkeys([has] if isinstance(has, str) else has or [])
    gone = [event for event in had if event not in has]
    if gone or has.get("pull_request") != had.get("pull_request"):
        yield f"it must still run on {', '.join(gone or ['pull_request'])}, as the template does"


def needed(jobs, name, seen=()):
    """The job and every job it waits for: when one of those is skipped, so is this one."""
    needs = jobs.get(name, {}).get("needs") or []
    found = {name}
    for job in [needs] if isinstance(needs, str) else needs:
        if job not in seen:
            found |= needed(jobs, job, (*seen, name))
    return found


def never_varies(condition):
    """`if: false`, `1 == 2`, `false && ...`: true for a condition that no run can change."""
    if condition is None:
        return False
    text = re.sub(r"'[^']*'|\s|\$\{\{|\}\}", lambda m: "''" if m[0][0] == "'" else "", str(condition)).lower()
    if text in ("true", "always()", "!cancelled()", "success()"):
        return False
    constant = re.search(r"(?<![=!]=)\bfalse\b(?![=!]=)", text)
    return bool(constant) or not re.search(r"\b(github|needs|inputs|vars)[.\[]", text)


def dump(project):
    """What `just` makes of the project's justfile, with its imports; it runs nothing."""
    return subprocess.run(
        ["just", "--justfile", project / "justfile", "--dump", "--dump-format", "json"],
        capture_output=True, text=True, check=False,
    )


def replaced_gates(project, render, listed, settings):
    out = dump(project)
    if out.returncode != 0:
        yield f"justfile cannot be read: {out.stderr.strip()}"
        return
    ours, starter = json.loads(out.stdout), json.loads(dump(render).stdout)
    theirs = starter["recipes"]
    if "SKIP_GATES" in ours["assignments"]:
        yield "justfile sets SKIP_GATES, which turns gates off in CI too; remove it"
    for name in RUNS_RECIPES:
        if ours["settings"].get(name) != starter["settings"].get(name) and name not in settings:
            yield (
                f"justfile sets `{name.replace('_', '-')}`, which changes how every gate runs. Remove it, or say why in "
                f'guards.toml, under [settings]: {name} = "<why>"'
            )
    loop = re.search(r"^\s*for gate in ([\w -]+); do", read(render / ".config/starter.just"), re.M)
    for gate in ["check", "cover", "cover-doc", "msrv", "_also", *loop[1].split()]:
        recipe = ours["recipes"].get(gate)
        if gate in listed:
            continue
        if recipe is None:
            yield f"the recipe `{gate}` is gone; import '.config/starter.just' in justfile"
        elif any(recipe[part] != theirs[gate][part] for part in ("body", "dependencies", "parameters", "attributes")):
            yield (
                f"your recipe `{gate}` replaces the starter's gate. Remove it, or say why in "
                f'guards.toml, under [recipes]: {gate} = "<why>"'
            )


def allows(text):
    """The lints a lints.toml turns off, each with its comment. lints.sh takes one entry per line."""
    found = {}
    for line in text.splitlines():
        if re.match("[a-z]", line):
            for tool, lints in tomllib.loads(line).items():
                for lint, level in lints.items():
                    if (level.get("level") if isinstance(level, dict) else level) == "allow":
                        found[f"{tool}.{lint}"] = line.partition("#")[2].strip()
    return found


def new_allows(project, render, base):
    before = at(project, base, "lints.toml")
    if before is None:  # the pull request that adopts the starter
        return
    old = allows(before)
    known = at(project, base, ".config/lints.toml") or ""
    for lint, note in allows(read(project / "lints.toml") or "").items():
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
    had, has = advisories(before), advisories(read(project / "deny.toml") or "")
    # The table replaces the starter's, so an ignore alone would let yanked versions in.
    if has and has.get("yanked") != "deny" and (not had or had.get("yanked") == "deny"):
        yield 'deny.toml: [advisories] replaces the starter\'s table, so add: yanked = "deny"'
    old = {ignored(entry)[0] for entry in had.get("ignore", [])}
    for entry in has.get("ignore", []):
        name, reason = ignored(entry)
        if name not in old and not has_reason(reason):
            yield f'deny.toml: the new ignore of {name} needs a reason: {{ id = "{name}", reason = "<why>" }}'


def advisories(text):
    return tomllib.loads(text).get("advisories", {})


def ignored(entry):
    if isinstance(entry, str):
        return entry, None
    return entry.get("id") or entry.get("crate") or "?", entry.get("reason")


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3] if len(sys.argv) > 3 else ""))
