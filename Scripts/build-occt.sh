#!/bin/bash
# Build the pinned, minimal OCCT toolkit set with a macOS 14.0 deployment target.
# Used only to produce the CAD module; the main app does not need OCCT to build.
set -euo pipefail
cd "$(dirname "$0")/.."

occt="$PWD/.build/occt"
install="$occt/install"
archive="$occt/OCCT-7.9.3.tar.gz"
expected="5ecf094ec6b12d5413dfb851d8c3590c354058aee556e32e408bdfbf8c357d57"
url="https://github.com/Open-Cascade-SAS/OCCT/archive/refs/tags/V7_9_3.tar.gz"
mkdir -p "$occt"

command -v cmake >/dev/null || { echo 'Install CMake and Ninja first: brew install cmake ninja' >&2; exit 1; }
command -v ninja >/dev/null || { echo 'Install CMake and Ninja first: brew install cmake ninja' >&2; exit 1; }
if [[ ! -f "$archive" ]]; then
    curl -fL --retry 3 "$url" -o "$archive"
fi
echo "$expected  $archive" | shasum -a 256 --check - >/dev/null || { echo 'Unexpected OCCT source checksum' >&2; exit 1; }
if [[ ! -d "$occt/OCCT-7_9_3" ]]; then
    tar -xzf "$archive" -C "$occt"
fi

cmake -S "$occt/OCCT-7_9_3" -B "$occt/build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DCMAKE_INSTALL_PREFIX="$install" \
    -DBUILD_MODULE_FoundationClasses=ON -DBUILD_MODULE_ModelingData=ON -DBUILD_MODULE_ModelingAlgorithms=ON \
    -DBUILD_MODULE_ApplicationFramework=ON -DBUILD_MODULE_DataExchange=ON \
    -DBUILD_MODULE_Visualization=OFF -DBUILD_MODULE_Draw=OFF -DBUILD_MODULE_DETools=OFF \
    -DUSE_TBB=OFF -DUSE_FREETYPE=OFF -DUSE_FREEIMAGE=OFF -DUSE_TK=OFF -DUSE_FFMPEG=OFF \
    -DUSE_OPENVR=OFF -DUSE_RAPIDJSON=OFF -DUSE_DRACO=OFF -DUSE_EIGEN=OFF \
    -DBUILD_DOC_Overview=OFF -DBUILD_SAMPLES_QT=OFF -DINSTALL_SAMPLES=OFF -DBUILD_RESOURCES=OFF
cmake --build "$occt/build" --parallel "${JOBS:-6}"
cmake --install "$occt/build"
echo "$install"
