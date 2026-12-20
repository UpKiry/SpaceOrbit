#!/bin/bash
# Fetch immutable inputs without installing npm packages or executing lifecycle scripts.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/sculta-ci
cd .build/sculta-ci
fetch() {
    local file="$1" digest="$2" url="$3"
    if [[ ! -f "$file" ]] || ! echo "$digest  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
        curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$url" -o "$file"
    fi
    echo "$digest  $file" | shasum -a 256 -c -
}
fetch npm.tgz b9b839d7802572881ad0e5f0371e60c4f2e6b358c25f07c55e58190100a53420 \
    https://registry.npmjs.org/sculta-3d/-/sculta-3d-0.4.6.tgz
tar -xOf npm.tgz package/wasm/sculta.wasm > sculta.wasm
if [[ "${1:-}" == --source ]]; then
    # npm gitHead for sculta-3d 0.4.6. Include the build tree and GPL license.
    fetch source.tar.gz 958ea1a325576e6bd7d95d119318840bc757e96db19f93e64f1a38e376f0d050 \
        https://codeload.github.com/wrong-nebula/sculta/tar.gz/c2d1aa94b5be42c4445678d0114efd30eaaed51a
fi
