#!/usr/bin/env python3
"""Compares DEPLOYMENT.md with the code it describes.

Checked: edge routes and methods, header names, environment variables (against
both the source and .env.example), cron schedules, and the GitHub secrets and
variables the workflows read. Tables are found by the HTML comments around
them, for example <!-- routes --> ... <!-- /routes -->.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOC = (ROOT / "DEPLOYMENT.md").read_text()
SRC = "\n".join(p.read_text() for p in sorted((ROOT / "edge-functions/src").rglob("*.ts")))
ENV_EXAMPLE = (ROOT / "edge-functions/.env.example").read_text()
WORKFLOWS = {p.name: p.read_text() for p in (ROOT / ".github/workflows").glob("*.yml")}
problems: list[str] = []


def section(name: str) -> str:
    match = re.search(rf"<!-- {name} -->\n(.*?)<!-- /{name} -->", DOC, re.S)
    if not match:
        sys.exit(f"::error::DEPLOYMENT.md has no <!-- {name} --> section")
    return match.group(1)


def first_column(name: str) -> set[str]:
    return set(re.findall(r"^\| `([^`]+)`", section(name), re.M))


def same(what: str, documented: set[str], actual: set[str]) -> None:
    for item in sorted(actual - documented):
        problems.append(f"{what} {item} is in the code but not in DEPLOYMENT.md")
    for item in sorted(documented - actual):
        problems.append(f"{what} {item} is in DEPLOYMENT.md but not in the code")


# Routes: `router.post("/path", ...)`. Requiring the leading slash skips calls
# such as c.get("requestId").
routes = {
    f"{method.upper()} {path}"
    for method, path in re.findall(r"\.(get|post|put|patch|delete)\(\s*[\"'`](/[^\"'`]*)[\"'`]", SRC)
}
same("route", first_column("routes"), routes)

# Every other mention of a route in the document has to exist too.
paths = {route.split()[1]: route.split()[0] for route in routes}
for method, path in re.findall(r"`(GET|POST|PUT|PATCH|DELETE) (/[^`\s]*)`", DOC):
    if f"{method} {path}" not in routes:
        problems.append(f"DEPLOYMENT.md mentions {method} {path}, which doesn't exist")
for line in DOC.splitlines():
    for path in re.findall(r"\$EDGE_FUNCTIONS_URL(/[\w/-]+)", line):
        method = (re.search(r"-X (\w+)", line) or [None, "GET"])[1]
        if paths.get(path) != method:
            problems.append(f"DEPLOYMENT.md calls {method} {path}, which doesn't exist")

# Headers: any X- header in the document, and Authorization, has to be read by
# the code.
read_headers = {h.lower() for h in re.findall(r"\.header\(\s*[\"'`]([\w-]+)[\"'`]", SRC)}
for header in sorted(set(re.findall(r"\bX-[A-Z][\w-]+", DOC)) | {"Authorization"}):
    if header.lower() not in read_headers:
        problems.append(f"DEPLOYMENT.md names the header {header}, which the code never reads")

# Environment. Names reach the code as process.env.X, process.env["X"], or in
# the { key: "X" } lists of validate-env.ts.
used = set(re.findall(r"process\.env\.([A-Z][A-Z0-9_]+)", SRC))
used |= set(re.findall(r"process\.env\[[\"'`]([A-Z][A-Z0-9_]+)", SRC))
used |= set(re.findall(r"\benv\.([A-Z][A-Z0-9_]+)", SRC))
used |= set(re.findall(r"\bkey:\s*[\"'`]([A-Z][A-Z0-9_]+)", SRC))
used -= {"NODE_ENV"}
documented = first_column("env")
same("environment variable", documented, used)
example = set(re.findall(r"^#?\s*([A-Z][A-Z0-9_]+)=", ENV_EXAMPLE, re.M))
for name in sorted(used - example):
    problems.append(f"{name} is read by the code but missing from edge-functions/.env.example")
for name in sorted(example - used):
    problems.append(f"{name} is in edge-functions/.env.example but never read")

same("cron schedule", first_column("cron"), set(re.findall(r"cron\.schedule\(\s*[\"'`]([^\"'`]+)", SRC)))

# deploy-ios.yml still reads its old secret names until the ios-shared-release
# branch merges, so until then its secrets are left out of the comparison.
shared_ios = "Pearson-Media/ios-release" in WORKFLOWS.get("deploy-ios.yml", "")
compared = "\n".join(t for n, t in WORKFLOWS.items() if shared_ios or n != "deploy-ios.yml")
code_lines = "\n".join(line for line in compared.splitlines() if not line.lstrip().startswith("#"))
secrets = set(re.findall(r"\bsecrets\.([A-Z][A-Z0-9_]+)", code_lines)) - {"GITHUB_TOKEN"}
documented = first_column("secrets")
if not shared_ios:
    documented = {n for n in documented if not n.startswith("IOS_") and n not in {"REVENUECAT_IOS_API_KEY", "SENTRY_DSN_IOS"}}
same("secret", documented, secrets)
same("repository variable", first_column("vars"), set(re.findall(r"\bvars\.([A-Z][A-Z0-9_]+)", code_lines)))

# Links to files and to headings in this document.
def slug(heading: str) -> str:
    return re.sub(r"[^\w\- ]", "", heading.strip().lower()).replace(" ", "-")


anchors = {slug(h) for h in re.findall(r"^#+ (.+)$", DOC, re.M)}
for target in re.findall(r"\]\((?!https?:|mailto:)([^)]+)\)", DOC):
    file, _, anchor = target.partition("#")
    if file and not (ROOT / file).exists():
        problems.append(f"DEPLOYMENT.md links to {file}, which doesn't exist")
    if not file and anchor not in anchors:
        problems.append(f"DEPLOYMENT.md links to #{anchor}, which doesn't exist")

for problem in problems:
    print(f"::error file=DEPLOYMENT.md::{problem}")
if problems:
    sys.exit(1)
print(f"DEPLOYMENT.md matches the code: {len(routes)} routes, {len(used)} variables, {len(secrets)} secrets.")
