#!/usr/bin/env python3
"""Checks the store listings before anyone uploads them.

  check-store-listing.py            run every check
  check-store-listing.py --lines    print each claim with file and line numbers

Checked: length limits, characters Play rejects, platform names Apple rejects, that each bullet in a
description has a row in claims.md whose evidence still exists, plan facts
against docs/platform-contract.md, privacy answers against
PrivacyInfo.xcprivacy, and the size and format of the graphics.
"""
import plistlib
import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LISTING = ROOT / "store-listing"
problems: list[str] = []


def fail(message: str) -> None:
    problems.append(message)


def table_rows(text: str) -> list[list[str]]:
    rows = [
        [cell.strip() for cell in line.strip().strip("|").split("|")]
        for line in text.splitlines()
        if line.lstrip().startswith("|")
    ]
    return [r for r in rows[1:] if not set("".join(r)) <= set("-: ")]


def block(text: str, name: str) -> str:
    match = re.search(rf"<!-- {name} -->\n(.*?)<!-- /{name} -->", text, re.S)
    if not match:
        sys.exit(f"::error::missing <!-- {name} --> section")
    return match.group(1)


# --- Fields and their limits. A limit is the number in the heading or row.
REQUIRED = {
    "app-store.md": {
        "App name": 30, "Subtitle": 30, "Promotional text": 170, "Keywords": 100, "Description": 4000,
    },
    "play-store.md": {"App name": 30, "Short description": 80, "Full description": 4000},
}
fields: dict[str, dict[str, str]] = {}
for name, limits in REQUIRED.items():
    text = (LISTING / name).read_text()
    found = {m[0]: m[1] for m in re.findall(r"^\| ([\w ]+) \(\d+\) \| (.+?) \|$", text, re.M)}
    found |= {m[0]: m[1] for m in re.findall(r"^### ([\w ]+) \(\d+\)\n+```text\n(.*?)\n```", text, re.S | re.M)}
    fields[name] = found
    for field, limit in limits.items():
        value = found.get(field)
        if not value:
            fail(f"{name}: no {field}")
        elif len(value) > limit:
            fail(f"{name}: {field} is {len(value)} characters, the limit is {limit}")

for name in REQUIRED:
    for field, value in fields[name].items():
        if re.search("[\U0001F000-\U0001FAFF\u2600-\u27BF\u2B50\uFE0F]", value):
            fail(f"{name}: {field} contains an emoji or symbol")
        if re.search(r"[!?]{2,}|\bbest\b|#1|\bdownload now\b|\binstall now\b", value, re.I):
            fail(f"{name}: {field} contains wording that Play's metadata policy rejects")

# App Store guideline 2.3.10. The release notes are shared by both stores.
for field, value in fields["app-store.md"].items():
    if re.search(r"\bandroid\b|\bgoogle\b|\bplay store\b", value, re.I):
        fail(f"app-store.md: {field} names another mobile platform, which guideline 2.3.10 forbids")

keywords = fields["app-store.md"].get("Keywords", "").split(",")
if any(k != k.strip() for k in keywords) or len(set(keywords)) != len(keywords):
    fail("app-store.md: keywords have spaces around commas or duplicates")

notes = re.findall(r"^## (\d+\.\d+\.\d+)\n+```text\n(.*?)\n```", (LISTING / "whats-new.md").read_text(), re.S | re.M)
if not notes:
    fail("whats-new.md: no release notes")
for version, text in notes:
    if len(text) > 500:
        fail(f"whats-new.md: {version} is {len(text)} characters, Play's limit is 500")
    if re.search(r"\bandroid\b|\bgoogle\b|\bplay store\b", text, re.I):
        fail(f"whats-new.md: {version} names another mobile platform, which Apple's guideline 2.3.10 forbids")

# --- Claims. Evidence is written as `path` has `text`.
EVIDENCE = re.compile(r"`([^`]+)` has `([^`]+)`")
claims: dict[str, dict[str, list[tuple[str, str]]]] = {}
for row in table_rows((LISTING / "claims.md").read_text()):
    if len(row) != 3:
        fail(f"claims.md: malformed row {row[:1]}")
        continue
    claims[row[0]] = {"app-store.md": EVIDENCE.findall(row[1]), "play-store.md": EVIDENCE.findall(row[2])}

for claim, sides in claims.items():
    for evidence in sides.values():
        for path, needle in evidence:
            file = ROOT / path
            line = 0
            if file.exists():
                lines = file.read_text().splitlines()
                line = next((n for n, text in enumerate(lines, 1) if needle in text), 0)
            if not line:
                fail(f"claims.md: '{claim}' cites `{needle}` in {path}, which isn't there. Fix the claim or the listing")
            elif "--lines" in sys.argv:
                print(f"{claim}\n    {path}:{line}  {needle}")

for name, field in (("app-store.md", "Description"), ("play-store.md", "Full description")):
    for bullet in re.findall(r"^\u2022 (.+)$", fields[name].get(field, ""), re.M):
        if not claims.get(bullet, {}).get(name):
            fail(f"{name}: '{bullet}' has no evidence in claims.md")

# --- Plans.
contract = (ROOT / "docs/platform-contract.md").read_text()
plans = re.search(r"^## Plans\n\n(\|.*?)\n\n", contract, re.S | re.M).group(1)
if table_rows(plans) != table_rows(block((LISTING / "README.md").read_text(), "plans")):
    fail("store-listing/README.md: the plans table differs from docs/platform-contract.md")
prices = set(re.findall(r"\$\d+\.\d\d", re.search(r"^List prices:.*$", contract, re.M).group(0)))
facts = {row[0]: row[1] for row in table_rows(plans)}
words = {1: "one", 2: "two", 3: "three", 4: "four", 5: "five", 6: "six", 7: "seven", 8: "eight", 9: "nine", 10: "ten"}
trackers = int(facts["Active (non-archived) trackers"])
history = int(re.search(r"\d+", facts["History shown per tracker"]).group(0))
free_line = f"{words[trackers].capitalize()} active trackers, the last {words[history]} entries for each"
for name, field in (("app-store.md", "Description"), ("play-store.md", "Full description")):
    text = fields[name].get(field, "")
    if set(re.findall(r"\$\d+\.\d\d", text)) != prices:
        fail(f"{name}: prices differ from the contract ({', '.join(sorted(prices))})")
    if free_line not in text:
        fail(f"{name}: the free plan should read '{free_line}'")

# --- Privacy.
manifest = plistlib.loads((ROOT / "LastLogged/PrivacyInfo.xcprivacy").read_bytes())
declared = {
    entry["NSPrivacyCollectedDataType"].removeprefix("NSPrivacyCollectedDataType"): (
        entry["NSPrivacyCollectedDataTypeLinked"],
        frozenset(p.removeprefix("NSPrivacyCollectedDataTypePurpose") for p in entry["NSPrivacyCollectedDataTypePurposes"]),
    )
    for entry in manifest["NSPrivacyCollectedDataTypes"]
}
answers = {
    row[1].strip("`"): (row[2] == "Yes", frozenset(p.strip().replace(" ", "") for p in row[3].split(",")))
    for row in table_rows(block((LISTING / "app-privacy.md").read_text(), "apple"))
}
for key in sorted(declared.keys() | answers.keys()):
    if key not in answers:
        fail(f"app-privacy.md: {key} is in PrivacyInfo.xcprivacy but not in the Apple table")
    elif key not in declared:
        fail(f"PrivacyInfo.xcprivacy: {key} is in app-privacy.md but not in the manifest")
    elif answers[key] != declared[key]:
        fail(f"{key}: app-privacy.md says {answers[key]}, PrivacyInfo.xcprivacy says {declared[key]}")
if manifest["NSPrivacyTracking"] or manifest.get("NSPrivacyTrackingDomains"):
    fail("PrivacyInfo.xcprivacy declares tracking; app-privacy.md says there is none")

# --- Graphics.
# Pillow's names for 8-bit PNG colour types 2 and 6, the two the stores take here.
PNG_MODES = {(8, 2): "RGB", (8, 6): "RGBA"}


def png_header(path: Path) -> "tuple[tuple[int, int], str] | None":
    """Size and mode from the IHDR chunk, or None if the file isn't a PNG."""
    with path.open("rb") as f:
        head = f.read(26)
    if len(head) < 26 or head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        return None
    width, height, depth, colour = struct.unpack(">IIBB", head[16:26])
    return (width, height), PNG_MODES.get((depth, colour), f"{depth}-bit type {colour}")


for file, size, mode, limit in (
    ("play-icon-512.png", (512, 512), "RGBA", 1024 * 1024),
    ("play-feature-graphic.png", (1024, 500), "RGB", 15 * 1024 * 1024),
):
    path = LISTING / "graphics" / file
    if not path.exists():
        fail(f"graphics/{file} is missing")
        continue
    if png_header(path) != (size, mode) or path.stat().st_size > limit:
            fail(f"graphics/{file} must be a {size[0]}x{size[1]} {mode} PNG of at most {limit} bytes")

for problem in problems:
    print(f"::error::{problem}")
if problems:
    sys.exit(1)
print(f"Store listings pass: {len(claims)} claims with evidence, {len(declared)} privacy types, graphics and limits.")
