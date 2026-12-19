#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
if [ "$#" -eq 0 ]; then
    python3 Scripts/build-cad.py .build/Frameworks -
elif [ "$#" -ne 1 ] || [ "$1" != "--3mf" ]; then
    echo "Usage: sh Tests/check.sh [--3mf]" >&2
    exit 2
fi
python3 Scripts/build-threemf.py .build/Frameworks -
swiftc -D ORBIT_CHECKS -module-cache-path "$PWD/.build/modules" Core/*.swift Spatial/*.swift Tests/*.swift -o .build/checks
.build/checks "$@"
