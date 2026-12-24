#!/bin/bash
# Read-only check, repeated by the release job after packaging.
set -euo pipefail
: "${RELEASE_TAG:?Missing release tag}"
refs=$(gh api "repos/$GITHUB_REPOSITORY/git/matching-refs/tags/$RELEASE_TAG" --jq '.[].ref')
if grep -Fxq "refs/tags/$RELEASE_TAG" <<< "$refs"; then
    echo "::error::The tag already exists. Choose a new version."
    exit 1
fi
