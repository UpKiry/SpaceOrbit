"""Produce a pinned, flat GCode package, separate from the app."""
import hashlib
import platform
import plistlib
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zlib

out = Path(".build/modules-gcode")
identity = sys.argv[1]
url = sys.argv[2]
if not ((url.startswith("https://github.com/UpKiry/SpaceOrbit/releases/download/") and url.endswith("/GCode.orbit")) or
        url == "http://127.0.0.1:18769/GCode.orbit"):
    raise ValueError("Expected a SpaceOrbit Release or local development URL")

def digest(data):
    return hashlib.sha256(data).hexdigest()

with tempfile.TemporaryDirectory() as temp:
    stage = Path(temp)
    subprocess.run([sys.executable, "Scripts/build-gcode.py", stage, identity], check=True)
    files = {}
    archive = {}
    for lib in sorted(stage.glob("*.dylib")):
        data = lib.read_bytes()
        files[lib.name] = dict(size=len(data), sha256=digest(data))
        archive[lib.name] = zlib.compress(data, 9)[2:-4]  # raw DEFLATE
    info = subprocess.check_output(["codesign", "-dv", stage / "libOrbitGCode.dylib"],
                                   stderr=subprocess.STDOUT, text=True)
    team = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", info, re.M)[1]
    package = plistlib.dumps(archive, fmt=plistlib.FMT_BINARY)
    catalog = dict(abi=1, arch=platform.machine(), team=team, url=url, files=files,
                   size=len(package), sha256=digest(package))
    (out / "download").mkdir(parents=True, exist_ok=True)
    (out / "download/GCode.orbit").write_bytes(package)
    (out / "GCode.plist").write_bytes(plistlib.dumps(catalog))
    print("GCode.orbit:", len(package), "bytes")
