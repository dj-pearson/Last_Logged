#!/usr/bin/env bash
# require-env.sh NAME... : fail when any named variable is empty.
# With DRY_RUN=true it warns instead, so a dry run can build without secrets.
# Prints names only, never values.
set -euo pipefail

missing=()
for name in "$@"; do
  value="${!name:-}"
  if [ -z "${value//[[:space:]]/}" ]; then
    missing+=("$name")
  elif [[ "$name" == *_URL && ! "$value" =~ ^https://[^[:space:]]+$ ]]; then
    echo "::error::$name must be an https:// URL"
    exit 1
  fi
done

if [ "${#missing[@]}" -gt 0 ]; then
  if [ "${DRY_RUN:-false}" = "true" ]; then
    echo "::warning::Not set: ${missing[*]}. Continuing because this is a dry run."
    exit 0
  fi
  echo "::error::Not set: ${missing[*]}. See DEPLOYMENT.md, 'GitHub Actions secrets and variables'."
  exit 1
fi
