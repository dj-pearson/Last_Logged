#!/usr/bin/env python3
"""Rules for .github/workflows that actionlint does not cover.

Every workflow must: pin actions to a commit SHA with a version comment, set
top-level permissions, set a concurrency group, give each job a timeout, and
keep ${{ }} expressions out of shell scripts.

Reusable workflows (deploy-ios.yml calls one) may use a tag, because their
owner is the same company.
"""
import re
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
OWN_ORG = "Pearson-Media/"
# Owned by the ios-shared-release branch, which replaces it. Review this entry
# when that branch merges.
EXEMPT = {"deploy-ios.yml"}
PINNED = re.compile(r"^[\w.-]+/[\w./-]+@[0-9a-f]{40}$")


def check(path: Path) -> list[str]:
    text = path.read_text()
    doc = yaml.safe_load(text)
    problems = []

    for number, line in enumerate(text.splitlines(), 1):
        match = re.match(r"\s*(?:-\s+)?uses:\s*(\S+)(.*)$", line)
        if not match:
            continue
        ref, rest = match.groups()
        if ref.startswith(("./", OWN_ORG)):
            continue
        if not PINNED.match(ref):
            problems.append(f"line {number}: {ref} is not pinned to a full commit SHA")
        elif not re.search(r"#\s*v\d", rest):
            problems.append(f"line {number}: {ref.split('@')[0]} has no version comment")

    permissions = doc.get("permissions")
    if permissions is None:
        problems.append("no top-level permissions")
    elif permissions != {} and permissions != {"contents": "read"}:
        problems.append("top-level permissions must be contents: read; widen them per job")
    if "concurrency" not in doc:
        problems.append("no concurrency group")

    for name, job in doc["jobs"].items():
        if "uses" in job:
            continue
        if "timeout-minutes" not in job:
            problems.append(f"job {name}: no timeout-minutes")
        for step in job["steps"]:
            if "${{" in str(step.get("run", "")):
                label = step.get("name") or str(step["run"]).splitlines()[0]
                problems.append(f"job {name}, step '{label}': pass ${{{{ }}}} values through env")
    return problems


def main() -> int:
    failed = 0
    for path in sorted((ROOT / ".github/workflows").glob("*.y*ml")):
        problems = check(path)
        if path.name in EXEMPT:
            if problems:
                print(f"::notice::{path.name}: {len(problems)} problems, exempt (see EXEMPT in scripts/check-workflows.py)")
            else:
                print(f"{path.name} complies now; remove it from EXEMPT")
            continue
        for problem in problems:
            failed += 1
            print(f"::error file=.github/workflows/{path.name}::{path.name}: {problem}")
    if not failed:
        print("Workflows follow the pinning, permission, timeout and input rules.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
