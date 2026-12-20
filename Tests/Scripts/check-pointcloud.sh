#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
vendor=Modules/PointCloud/vendor/lazperf
xcrun clang++ -std=c++17 -O2 -DLAZPERF_VENDORED -I Modules/PointCloud/vendor \
    Tests/Checks/PointCloud/Checks.cpp Modules/PointCloud/Cloud.cpp "$vendor"/*.cpp "$vendor"/detail/*.cpp -o "$tmp/test"
"$tmp/test" "$tmp"
echo "PointCloud checks passed"
