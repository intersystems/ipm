#!/usr/bin/env bash
# Prints the version base (X.Y.Z) from module.xml for HEAD of the repo in the current directory.
# Fails if the base is not newer than the last stable release tag reachable from HEAD.
#
#   bash .github/scripts/version-base.sh                 # 0.11.0
#   bash .github/scripts/version-base.sh --last-release  # 0.10.11, or an empty line
set -euo pipefail

if [ "$(git rev-parse --is-shallow-repository)" = "true" ]; then
    echo "This is a shallow clone, so release tags may be missing. Check out with fetch-depth: 0." >&2
    exit 1
fi

# Highest vX.Y.Z tag in HEAD's history, without the v. Uses the highest rather than the nearest tag,
# because a maintenance branch merged forward brings in an older line's tags.
last_release() {
    git tag --merged HEAD -l 'v[0-9]*.[0-9]*.[0-9]*' | { grep -v -- - || true; } | sort -V | tail -1 | sed 's/^v//'
}

if [ "${1:-}" = "--last-release" ]; then
    last_release
    exit 0
fi

base="$(sed -n 's:.*<Version>\([^<]*\)</Version>.*:\1:p' module.xml | head -1 | cut -d- -f1)"
if [ -z "$base" ]; then
    echo "module.xml has no <Version>" >&2
    exit 1
fi

tag="$(last_release)"
if [ -n "$tag" ] && { [ "$base" = "$tag" ] || [ "$(printf '%s\n' "$base" "$tag" | sort -V | tail -1)" != "$base" ]; }; then
    next="${tag%.*}.$((${tag##*.} + 1))"
    echo "module.xml version $base is not newer than release v$tag. Rebase if the target branch already has the bump. Otherwise bump it to $next-SNAPSHOT." >&2
    exit 1
fi

echo "$base"
