"""Build the optional 3MF parser as a signed standalone Swift module library."""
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
    library = stage / "libOrbitThreeMF.dylib"
    run(["xcrun", "swiftc", "-O", "-swift-version", "5",
         "-target", "%s-apple-macosx14.0" % platform.machine(),
         "-emit-library", "-module-name", "OrbitThreeMF",
         "-module-cache-path", str(repo / ".build/modules"),
         "-Xlinker", "-install_name", "-Xlinker", "@loader_path/libOrbitThreeMF.dylib",
         str(repo / "Sources/Shared/Spatial/Mesh.swift"), str(repo / "Modules/ThreeMF/ThreeMF.swift"),
         str(repo / "Modules/ThreeMF/Bridge.swift"), "-o", str(library)], cwd=repo)
    info = subprocess.check_output(["otool", "-l", str(library)], text=True)
    match = re.search(r"^\s*minos (\d+(?:\.\d+)*)\s*$", info, re.M)
    if not match or tuple(int(x) for x in match.group(1).split("."))[:2] > (14, 0):
        raise ValueError("3MF module minimum macOS is not 14.0 or lower")
    run(["codesign", "--force", "--options", "runtime", "--sign", identity, str(library)])
    output.mkdir(parents=True, exist_ok=True)
    target = output / library.name
    if target.exists():
        target.unlink()
    shutil.copy2(library, target)
