#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
python3 Scripts/build-cad.py .build/Frameworks -
python3 Scripts/build-threemf.py .build/Frameworks -
swiftc -D ORBIT_CHECKS -module-cache-path "$PWD/.build/modules" Core/*.swift Spatial/*.swift Tests/*.swift -o .build/checks
.build/checks
