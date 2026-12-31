#!/usr/bin/env bash
# Tests for release-version.sh. Run: bash .github/scripts/release-version.test.sh
set -uo pipefail

script="$(dirname "$0")/release-version.sh"
failures=0

# expect_latest <name> <version> <expected latest> <tags...>
expect_latest() {
  local name="$1" version="$2" expected="$3"
  shift 3
  local output
  if ! output=$(printf '%s\n' "$@" | bash "$script" "$version" 2>&1); then
    echo "FAIL $name: exited non-zero: $output"
    failures=$((failures + 1))
    return
  fi
  local want
  want=$(printf 'version=%s\nlatest=%s' "$version" "$expected")
  if [[ "$output" != "$want" ]]; then
    echo "FAIL $name: got '$output', want '$want'"
    failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

# expect_error <name> <version>
expect_error() {
  local name="$1" version="$2"
  if printf '9.11.0\n' | bash "$script" "$version" >/dev/null 2>&1; then
    echo "FAIL $name: '$version' was accepted"
    failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

expect_latest "highest stable tag" 9.12.0 true 9.10.0 9.11.0 9.12.0
expect_latest "version not tagged yet" 9.12.0 true 9.10.0 9.11.0
expect_latest "older line after newer" 8.6.124 false 8.6.123 9.11.0 9.12.0 8.6.124
expect_latest "lower than highest" 9.11.0 false 9.11.0 9.12.0
expect_latest "numeric, not lexical" 9.10.10 true 9.10.9 9.10.10 9.9.0
expect_latest "prerelease is never latest" 9.13.0-alpha.1 false 9.12.0 9.13.0-alpha.1
expect_latest "prerelease tags ignored" 9.12.0 true 9.12.0 9.13.0-alpha.15 9.13.0-beta.1
expect_latest "non-release tags ignored" 9.12.0 true 9.12.0 v10.0.0 10.0 release-10.0.0
expect_latest "no tags at all" 1.0.0 true
expect_latest "rerun gives same answer" 9.12.0 true 9.12.0 9.12.0
expect_error "empty version" ""
expect_error "leading v" v9.12.0
expect_error "two components" 9.12
expect_error "shell characters" '9.12.0;echo'
expect_error "path" refs/tags/9.12.0

if (( failures > 0 )); then
  echo "$failures test(s) failed"
  exit 1
fi
echo "all tests passed"
