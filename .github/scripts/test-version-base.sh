#!/usr/bin/env bash
# Tests version-base.sh against throwaway git repos.
# Run: bash .github/scripts/test-version-base.sh
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/version-base.sh"
TMP_PARENT="${TMPDIR:-/tmp}"
ROOT="$(mktemp -d "$TMP_PARENT/version-base-test.XXXXXX")"
case "$ROOT" in
    "$TMP_PARENT"/?*) ;;
    *) echo "Refusing to use temp root '$ROOT'" >&2; exit 1 ;;
esac
trap 'rm -rf -- "$ROOT"' EXIT

FAILED=0

# new_repo <name> <module version>: creates and enters a repo with one commit.
new_repo() {
    mkdir "$ROOT/$1"
    cd "$ROOT/$1"
    git init -q -b main
    git config user.name test
    git config user.email test@example.com
    git config commit.gpgsign false
    git config tag.gpgsign false
    git config core.autocrlf false
    printf '<Version>%s</Version>\n' "$2" > module.xml
    git add module.xml
    git commit -qm initial
}

# commit: adds an empty commit to the current branch.
commit() {
    git commit -q --allow-empty -m "commit $RANDOM"
}

# expect_output <case> <expected> [args...]: script must exit 0 and print expected.
expect_output() {
    local name="$1" expected="$2" got
    shift 2
    if got="$(bash "$SCRIPT" "$@" 2>&1)" && [ "$got" = "$expected" ]; then
        echo "PASS $name"
    else
        echo "FAIL $name: expected '$expected' got '$got'"
        FAILED=1
    fi
}

# expect_failure <case> <stderr text> [args...]: script must exit non-zero with text on stderr.
expect_failure() {
    local name="$1" text="$2" err
    shift 2
    if err="$(bash "$SCRIPT" "$@" 2>&1 >/dev/null)"; then
        echo "FAIL $name: expected failure containing '$text' got exit 0"
        FAILED=1
    elif [[ "$err" == *"$text"* ]]; then
        echo "PASS $name"
    else
        echo "FAIL $name: expected failure containing '$text' got '$err'"
        FAILED=1
    fi
}

# --last-release mode: tag selection.

new_repo last-none 0.10.0-SNAPSHOT
expect_output "last-release none" "" --last-release

new_repo last-ignore-prerelease 0.10.11-SNAPSHOT
git tag v0.10.10
commit
git tag v0.10.11-beta.3
expect_output "last-release ignore-prerelease" "0.10.10" --last-release

new_repo last-unreachable 0.10.11-SNAPSHOT
git tag v0.10.10
git checkout -qb side
commit
git tag v0.10.20
git checkout -q main
commit
expect_output "last-release unreachable" "0.10.10" --last-release

new_repo last-merged-older-line 0.11.1-SNAPSHOT
git checkout -qb side
commit
git tag v0.10.12
git checkout -q main
commit
git tag v0.11.0
git merge -q --no-edit side
expect_output "last-release merged-older-line" "0.11.0" --last-release

new_repo last-numeric 0.10.11-SNAPSHOT
git tag v0.10.9
commit
git tag v0.10.10
expect_output "last-release numeric" "0.10.10" --last-release

new_repo last-released 0.10.11-SNAPSHOT
git tag v0.10.11
expect_output "last-release released" "0.10.11" --last-release

# Default mode: version comparison.

new_repo pending 0.10.11-SNAPSHOT
git tag v0.10.10
expect_output "pending" "0.10.11"

new_repo released 0.10.11-SNAPSHOT
git tag v0.10.11
expect_failure "released" "bump it to 0.10.12-SNAPSHOT"

new_repo behind 0.10.9-SNAPSHOT
git tag v0.10.11
expect_failure "behind" "bump it to 0.10.12-SNAPSHOT"

new_repo minor-bump 0.11.0-SNAPSHOT
git tag v0.10.11
expect_output "minor-bump" "0.11.0"

new_repo no-tags 0.10.0-SNAPSHOT
expect_output "no-tags" "0.10.0"

new_repo numeric-compare 0.10.10-SNAPSHOT
git tag v0.10.9
expect_output "numeric-compare" "0.10.10"

git clone -q --depth 1 "file://$ROOT/pending" "$ROOT/shallow"
cd "$ROOT/shallow"
expect_failure "shallow" "shallow"

exit "$FAILED"
