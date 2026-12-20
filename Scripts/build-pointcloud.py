"""Build the standalone PointCloud library. Requires Xcode command line tools."""
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile

repo = Path(__file__).resolve().parent.parent
output = Path(sys.argv[1])
identity = sys.argv[2] or "-"
module = repo / "Modules/PointCloud"
run = subprocess.check_call
target = platform.machine() + "-apple-macosx14.0"
with tempfile.TemporaryDirectory() as directory:
    stage = Path(directory)
    vendor = module / "vendor/lazperf"
    sources = [module / "Cloud.cpp", *sorted(vendor.glob("*.cpp")), *sorted((vendor / "detail").glob("*.cpp"))]
    objects = []
    for index, source in enumerate(sources):
        obj = stage / (str(index) + ".o")
        run(["xcrun", "clang++", "-std=c++17", "-O2", "-fPIC", "-fvisibility=hidden",
             "-DLAZPERF_VENDORED", "-target", target, "-I", str(vendor.parent),
             "-c", str(source), "-o", str(obj)])
        objects.append(str(obj))
    library = stage / "libOrbitPointCloud.dylib"
    run(["xcrun", "swiftc", "-O", "-swift-version", "5", "-target", target,
         "-emit-library", "-module-name", "OrbitPointCloud",
         "-module-cache-path", str(stage / "swift-cache"),
         "-Xlinker", "-install_name", "-Xlinker", "@loader_path/libOrbitPointCloud.dylib",
         str(module / "Bridge.swift"), *objects, "-lc++", "-o", str(library)])
    info = subprocess.check_output(["otool", "-l", str(library)], text=True)
    match = re.search(r"^\s*minos (\d+(?:\.\d+)*)\s*$", info, re.M)
    if not match or tuple(int(x) for x in match.group(1).split("."))[:2] > (14, 0):
        raise ValueError("PointCloud module minimum macOS is not 14.0 or lower")
    run(["codesign", "--force", "--options", "runtime", "--sign", identity, str(library)])
    output.mkdir(parents=True, exist_ok=True)
    target_file = output / library.name
    if target_file.exists():
        target_file.unlink()
    shutil.copy2(library, target_file)
