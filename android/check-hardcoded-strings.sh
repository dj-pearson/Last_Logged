#!/usr/bin/env bash
# Fails when text a user could read is written in Kotlin instead of strings.xml.
#
# A literal counts as text when it starts with a capital letter followed by a lower-case
# one, or holds two words. Log messages, exceptions, annotations, tags and formats don't
# reach the user and are skipped, as are the files in EXEMPT, each for its stated reason.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

python3 - "$ROOT/app/src/main/java" <<'PY'
import re
import sys
from pathlib import Path

EXEMPT = {
    "CategoryTemplates.kt": "names that are saved as the user's own data and synced with iOS",
    "DefaultCategories.kt": "the same",
    "Migrations.kt": "SQL",
    "Licenses.kt": "names of other people's projects",
}
DEVELOPER = re.compile(
    r"\bAppLog\.|\bLog\.|Exception\(|\berror\(|\brequire|\bcheck(NotNull)?\(|\blabel = \"|\bTAG\b"
    r"|setRequestProperty|DateTimeFormatter|DateFormat|runAsync\("
)
ANNOTATION = re.compile(r"@\w+\s*\((?:[^()\"]|\"\"\".*?\"\"\"|\"(?:\\.|[^\"\\])*\"|\([^()]*\))*\)", re.S)
COMMENT = re.compile(r"/\*.*?\*/|(?<![:\"])//[^\n]*", re.S)
LITERAL = re.compile(r'"((?:\\.|[^"\\])*)"')
TEXT = re.compile(r"^[A-Z][a-z]|[A-Za-z]{2,} [a-z]{2,}")

found = 0
for path in sorted(Path(sys.argv[1]).rglob("*.kt")):
    if path.name in EXEMPT:
        continue
    blank = lambda match: "\n" * match.group(0).count("\n")
    source = ANNOTATION.sub(blank, COMMENT.sub(blank, path.read_text()))
    for number, line in enumerate(source.splitlines(), 1):
        if DEVELOPER.search(line):
            continue
        for literal in LITERAL.findall(line):
            if TEXT.search(re.sub(r"\$\{[^}]*\}|\$\w+", "", literal)):
                found += 1
                print(f'{path.relative_to(sys.argv[1])}:{number}: "{literal}"')
if found:
    print("::error::Hardcoded user-facing strings found. Move them to res/values/strings.xml.")
    sys.exit(1)
print("No hardcoded user-facing strings.")
PY
