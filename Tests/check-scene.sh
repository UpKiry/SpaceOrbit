#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
python3 Scripts/build-scene.py .build/scene-checks -
xcrun swiftc Tests/Scene/Checks.swift -o .build/scene-checks/check
cache=${ORBIT_SCENE_CACHE:-"$PWD/.build/scene"}
.build/scene-checks/check "$PWD/.build/scene-checks/libOrbitScene.dylib" "$cache/assimp-6.0.2/test/models"
