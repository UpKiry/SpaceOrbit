#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
all=false
if [ "$#" -eq 1 ] && [ "$1" = "--all" ]; then
    all=true
    shift
fi
if [ "$all" = true ] || { [ "$#" -eq 1 ] && [ "$1" = "--sculta" ]; }; then
    : "${SCULTA_WASM:?Set SCULTA_WASM to sculta-3d 0.4.6 wasm/sculta.wasm}"
    SCULTA_OUTPUT=.build/checks-sculta python3 Scripts/package-sculta.py "$SCULTA_WASM" TESTTEAM01
fi
if [ "$#" -eq 0 ]; then
    python3 Scripts/build-cad.py .build/Frameworks -
elif [ "$#" -ne 1 ] || { [ "$1" != "--3mf" ] && [ "$1" != "--gltf" ] && [ "$1" != "--sculta" ]; }; then
    echo "Usage: sh Tests/check.sh [--all|--3mf|--gltf|--sculta]" >&2
    exit 2
fi
if [ "$#" -eq 0 ] || [ "$1" = "--3mf" ]; then
    python3 Scripts/build-threemf.py .build/Frameworks -
fi
if [ "$#" -eq 0 ] || [ "$1" = "--gltf" ]; then
    python3 Scripts/build-gltf.py .build/Frameworks -
fi
swiftc -D ORBIT_CHECKS -module-cache-path "$PWD/.build/modules" Sources/Shared/Core/*.swift Sources/Shared/Spatial/*.swift Tests/Checks/Spatial/*.swift -o .build/checks
.build/checks "$@"
if [ "$#" -eq 0 ]; then
    if [ "$all" = true ]; then .build/checks --sculta; fi
    sh Tests/Scripts/check-gcode.sh
    sh Tests/Scripts/check-scene.sh
    sh Tests/Scripts/check-pointcloud.sh
fi
