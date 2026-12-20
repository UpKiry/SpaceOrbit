"""Build the optional glTF parser as a signed standalone Swift module library."""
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
run = subprocess.check_call

with tempfile.TemporaryDirectory() as directory:
    stage = Path(directory)
    library = stage / "libOrbitGLTF.dylib"
    module = sorted(str(path) for path in (repo / "Modules/GLTF").glob("*.swift"))
    if not module:
        raise ValueError("No glTF module sources in Modules/GLTF/")
    run(["xcrun", "swiftc", "-O", "-swift-version", "5",
         "-target", "%s-apple-macosx14.0" % platform.machine(),
         "-emit-library", "-module-name", "OrbitGLTF",
         "-module-cache-path", str(repo / ".build/modules"),
         "-Xlinker", "-install_name", "-Xlinker", "@loader_path/libOrbitGLTF.dylib",
         str(repo / "Sources/Shared/Spatial/Mesh.swift"), *module, "-o", str(library)], cwd=repo)
    info = subprocess.check_output(["otool", "-l", str(library)], text=True)
    match = re.search(r"^\s*minos (\d+(?:\.\d+)*)\s*$", info, re.M)
    if not match or tuple(int(x) for x in match.group(1).split("."))[:2] > (14, 0):
        raise ValueError("glTF module minimum macOS is not 14.0 or lower")
    run(["codesign", "--force", "--options", "runtime", "--sign", identity, str(library)])
    output.mkdir(parents=True, exist_ok=True)
    target = output / library.name
    if target.exists():
        target.unlink()
    shutil.copy2(library, target)
