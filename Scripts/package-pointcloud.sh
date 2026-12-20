#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Apple Development:/ && !/CSSMERR/ {print $2}')}"
[[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] || { echo 'Specify SIGN_IDENTITY' >&2; exit 1; }
python3 Scripts/package-pointcloud.py "$identity" "${1:-http://127.0.0.1:18768/PointCloud.orbit}"
