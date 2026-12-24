"""Build the Scene module with a pinned, static, importer-only Assimp."""
from pathlib import Path
import hashlib
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request

repo = Path(__file__).resolve().parent.parent
output = Path(sys.argv[1]).resolve()
identity = sys.argv[2] or "-"
cache = Path(os.environ.get("ORBIT_SCENE_CACHE", repo / ".build/scene")).resolve()
cache.mkdir(parents=True, exist_ok=True)
archive = cache / "assimp-6.0.2.tar.gz"
source = cache / "assimp-6.0.2"
build = cache / "build"
sha = "d1822d9a19c9205d6e8bc533bf897174ddb360ce504680f294170cc1d6319751"
if not archive.exists():
    temporary = archive.with_suffix(".partial")
    try:
        urllib.request.urlretrieve("https://github.com/assimp/assimp/archive/refs/tags/v6.0.2.tar.gz", temporary)
        if hashlib.sha256(temporary.read_bytes()).hexdigest() != sha:
            raise ValueError("Assimp archive checksum mismatch")
        temporary.replace(archive)
    finally:
        temporary.unlink(missing_ok=True)
if hashlib.sha256(archive.read_bytes()).hexdigest() != sha:
    raise ValueError("Assimp archive checksum mismatch")
if not source.exists():
    with tarfile.open(archive) as tar:
        for item in tar.getmembers():
            path = (cache / item.name).resolve()
            if source not in path.parents and path != source:
                raise ValueError("Unexpected archive path")
            if not (item.isfile() or item.isdir()):
                raise ValueError("Unexpected archive entry")
        tar.extractall(cache)

def run(*args):
    subprocess.check_call([str(a) for a in args], cwd=repo)

arch = platform.machine()
# Only the exact CI cache for this script and toolchain may supply Assimp.
# The verified source archive, test fixtures and our own bridge are still required.
if os.environ.get("ORBIT_ASSIMP_CACHE_HIT") == "true":
    for relative in ("lib/libassimp.a", "include/assimp/config.h", "include/assimp/revision.h"):
        if not (build / relative).is_file():
            raise ValueError(f"Incomplete Assimp cache: {relative}")
else:
    run("cmake", "-S", source, "-B", build, "-G", "Ninja",
        "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_OSX_DEPLOYMENT_TARGET=14.0",
        f"-DCMAKE_OSX_ARCHITECTURES={arch}", "-DBUILD_SHARED_LIBS=OFF",
        "-DCMAKE_POSITION_INDEPENDENT_CODE=ON", "-DASSIMP_BUILD_TESTS=OFF",
        "-DASSIMP_BUILD_ASSIMP_TOOLS=OFF", "-DASSIMP_BUILD_SAMPLES=OFF",
        "-DASSIMP_BUILD_ALL_IMPORTERS_BY_DEFAULT=OFF", "-DASSIMP_BUILD_FBX_IMPORTER=ON",
        "-DASSIMP_BUILD_COLLADA_IMPORTER=ON", "-DASSIMP_BUILD_3DS_IMPORTER=ON",
        "-DASSIMP_BUILD_ALL_EXPORTERS_BY_DEFAULT=OFF", "-DASSIMP_BUILD_ZLIB=OFF",
        "-DASSIMP_WARNINGS_AS_ERRORS=OFF")
    run("cmake", "--build", build, "--parallel", "4")
output.mkdir(parents=True, exist_ok=True)
library = output / "libOrbitScene.dylib"
obj = cache / "bridge.o"
run("xcrun", "clang++", "-std=c++17", "-O2", "-target", f"{arch}-apple-macosx14.0",
    "-I", source / "include", "-I", build / "include", "-c",
    repo / "Modules/Scene/Bridge.cpp", "-o", obj)
run("xcrun", "swiftc", "-O", "-swift-version", "5", "-target", f"{arch}-apple-macosx14.0",
    "-emit-library", "-module-name", "OrbitScene", "-module-cache-path", cache / "swift-cache",
    "-Xlinker", "-install_name", "-Xlinker", "@loader_path/libOrbitScene.dylib",
    repo / "Modules/Scene/Scene.swift", obj, build / "lib/libassimp.a", "-lc++", "-lz", "-o", library)
info = subprocess.check_output(["otool", "-l", str(library)], text=True)
match = re.search(r"^\s*minos (\d+(?:\.\d+)*)\s*$", info, re.M)
if not match or tuple(map(int, match.group(1).split(".")))[:2] > (14, 0):
    raise ValueError("Scene module minimum macOS exceeds 14.0")
run("codesign", "--force", "--options", "runtime", "--sign", identity, library)
