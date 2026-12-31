#!/usr/bin/env bash
# Decide whether a release version should also be tagged `latest`.
#
# Usage: release-version.sh <version> < tags.txt
#
# Reads the repository's tag names, one per line, on standard input.
# Prints two lines in GitHub Actions output format:
#   version=<version>
#   latest=<true|false>
#
# `latest` is true only when <version> is a stable X.Y.Z and no stable tag
# is higher (compared numerically). The version does not have to be among
# the tags yet. Prereleases (X.Y.Z-suffix) are never `latest`. Exits 1 if
# <version> is not X.Y.Z or X.Y.Z-suffix.
set -euo pipefail

version="${1:-}"
release_pattern='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$'
stable_pattern='^[0-9]+\.[0-9]+\.[0-9]+$'

if [[ ! "$version" =~ $release_pattern ]]; then
  echo "::error::'$version' is not a release version (expected X.Y.Z or X.Y.Z-suffix)" >&2
  exit 1
fi

latest=false
if [[ "$version" =~ $stable_pattern ]]; then
  highest=$( { grep -E "$stable_pattern" || true; echo "$version"; } | sort -V | tail -n 1)
  if [[ "$version" == "$highest" ]]; then
    latest=true
  fi
fi

echo "version=$version"
echo "latest=$latest"
