#!/usr/bin/env bash
# One Node major everywhere: .nvmrc decides, the Dockerfile and package.json
# engines have to allow it, and workflows have to read it from .nvmrc.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

major="$(tr -dc '0-9.' < .nvmrc | cut -d. -f1)"
status=0
bad() { echo "::error::$1"; status=1; }

while read -r image; do
  [[ "$image" =~ ^node:${major}([.-]|$|@) ]] || bad "edge-functions/Dockerfile uses $image, .nvmrc says $major"
done < <(grep -oE 'node:[^[:space:]]+' edge-functions/Dockerfile)

for package in website edge-functions; do
  range="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("engines", {}).get("node", ""))' "$package/package.json")"
  if [[ "$range" =~ ^\>=([0-9]+) ]]; then
    [ "${BASH_REMATCH[1]}" -le "$major" ] || bad "$package needs Node $range, .nvmrc says $major"
  elif [[ ! "$range" =~ ^[\^~]?${major}(\.|$) ]]; then
    bad "$package engines.node is '$range', .nvmrc says $major"
  fi
done

if grep -nE '^[^#]*node-version:' .github/workflows/*.yml; then
  bad "Use node-version-file: .nvmrc in workflows"
fi

[ "$status" -eq 0 ] && echo "Node $major is used throughout."
exit "$status"
