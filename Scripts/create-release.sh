#!/bin/bash
# Run only in the release job, with its exact signed candidate downloaded to dist/.
set -euo pipefail
[[ "$GITHUB_REF" == refs/heads/main && "$GITHUB_REPOSITORY" == UpKiry/SpaceOrbit ]]
[[ "$RELEASE_MODE" == draft || "$RELEASE_MODE" == prerelease ]]
python3 Tests/Scripts/check-release-metadata.py "$RELEASE_TAG"
test "$(cat dist/COMMIT)" = "$GITHUB_SHA"
assets=("dist/SpaceOrbit-$RELEASE_TAG-arm64.zip" dist/CAD.orbit dist/3MF.orbit dist/glTF.orbit
        dist/Sculta.orbit dist/Scene.orbit dist/PointCloud.orbit dist/GCode.orbit)
python3 Tests/Scripts/check-extensions.py --assets "$RELEASE_TAG" "${assets[@]}"

# Only the write job can reliably see unpublished drafts. Fail closed on API errors.
releases="repos/$GITHUB_REPOSITORY/releases"
release_ids() {
    gh api --paginate "$releases?per_page=100" --jq ".[] | select(.tag_name == \"$RELEASE_TAG\") | .id"
}
bash Scripts/check-new-tag.sh
existing=$(release_ids)
if [[ -n "$existing" ]]; then
    echo '::error::Release or draft already exists.'
    exit 1
fi
gh release create "$RELEASE_TAG" "${assets[@]}" --repo "$GITHUB_REPOSITORY" \
    --target "$GITHUB_SHA" --title "SpaceOrbit $RELEASE_TAG" --notes-file Docs/release-notes.md \
    --draft --prerelease --latest=false
release_id=$(release_ids)
[[ "$release_id" =~ ^[0-9]+$ ]]
verify_release() {
    gh api "$releases/$release_id" > "$RUNNER_TEMP/release.json"
    python3 Tests/Scripts/check-release-assets.py "$RUNNER_TEMP/release.json" "$RELEASE_TAG" "$GITHUB_SHA" "$1" "${assets[@]}"
}
verify_release draft
if [[ "$RELEASE_MODE" == prerelease ]]; then
    bash Scripts/check-new-tag.sh
    gh api --method PATCH "$releases/$release_id" -F draft=false -F prerelease=true -f make_latest=false --silent
    verify_release prerelease
    sha=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/tags/$RELEASE_TAG" --jq '.object.sha')
    test "$sha" = "$GITHUB_SHA"
fi
echo "Verified $RELEASE_MODE $RELEASE_TAG at $GITHUB_SHA (${#assets[@]} assets)." >> "$GITHUB_STEP_SUMMARY"
