#!/usr/bin/env bash
# Works out and validates the parameters of an Android release for
# deploy-android.yml. Reads INPUT_* and the GITHUB_* variables; writes
# version, code, track, status, user_fraction, dry_run and environment to
# $GITHUB_OUTPUT. Nothing from an input is ever evaluated.
set -euo pipefail

fail() { echo "::error::$1"; exit 1; }

semver='^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})$'

if [[ "${GITHUB_REF:-}" == refs/tags/* ]]; then
  version="${INPUT_VERSION:-}"
  [ -n "$version" ] || version="${GITHUB_REF#refs/tags/v}"
elif [ -n "${INPUT_VERSION:-}" ]; then
  version="$INPUT_VERSION"
else
  latest="$(git tag -l 'v*' --sort=-v:refname | sed 's/^v//' | grep -E "$semver" | head -n 1 || true)"
  if [ -z "$latest" ]; then
    version="1.0.0"
  else
    version="${latest%.*}.$(( ${latest##*.} + 1 ))"
  fi
fi
[[ "$version" =~ $semver ]] || fail "Version must look like 1.2.3 (a tag must look like v1.2.3)"

# Play rejects anything above 2100000000, and any code it has seen before.
code="${INPUT_VERSION_CODE:-}"
[ -n "$code" ] || code="${GITHUB_RUN_NUMBER:-}"
[[ "$code" =~ ^[1-9][0-9]{0,9}$ ]] && [ "$code" -le 2100000000 ] \
  || fail "versionCode must be a whole number from 1 to 2100000000"

track="${INPUT_TRACK:-internal}"
case "$track" in
  internal | alpha | beta | production) ;;
  *) fail "Unknown track" ;;
esac

dry_run="${INPUT_DRY_RUN:-false}"
[ -n "$dry_run" ] || dry_run=false
[[ "$dry_run" == true || "$dry_run" == false ]] || fail "dry_run must be true or false"

status=completed
fraction=""
if [ "$track" = production ]; then
  fraction="${INPUT_USER_FRACTION:-0.1}"
  [[ "$fraction" =~ ^(0\.[0-9]{1,4}|1|1\.0{1,4})$ && ! "$fraction" =~ ^0\.0+$ ]] \
    || fail "user_fraction must be above 0 and at most 1, for example 0.1"
  if [[ "$fraction" == 1* ]]; then
    fraction=""
  else
    status=inProgress
  fi
fi

if [ "$dry_run" = true ]; then
  environment=play-dry-run
elif [ "$track" = production ]; then
  environment=play-production
else
  environment=play-testing
fi

{
  echo "version=$version"
  echo "code=$code"
  echo "track=$track"
  echo "status=$status"
  echo "user_fraction=$fraction"
  echo "dry_run=$dry_run"
  echo "environment=$environment"
} | tee -a "${GITHUB_OUTPUT:-/dev/null}"
