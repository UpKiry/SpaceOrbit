"""Package the pinned Sculta 0.4.6 engine for local use or GitHub Releases."""
import hashlib
from pathlib import Path
import os
import platform
import plistlib
import re
import sys
import zlib

if len(sys.argv) not in (3, 4) or not re.fullmatch(r"[A-Z0-9]{10}", sys.argv[2]):
    sys.exit("Usage: python3 Scripts/package-sculta.py path/to/sculta.wasm TEAM_ID [RELEASE_URL]")
url = "https://github.com/UpKiry/SpaceOrbit/releases/download/v0.0.0-local/Sculta.orbit"
if len(sys.argv) == 4:
    url = sys.argv[3]
    if not re.fullmatch(r"https://github\.com/UpKiry/SpaceOrbit/releases/download/v[0-9A-Za-z.-]+/Sculta\.orbit", url):
        sys.exit("Invalid Sculta release URL")
engine = Path(sys.argv[1]).read_bytes()
digest = hashlib.sha256(engine).hexdigest()
if digest != "ecc2059dc9b40a2a5a0be4de0147a12227dbd45405714ecfccac6bb23f4513d3":
    sys.exit("Expected the pinned sculta-3d 0.4.6 WASM")
archive = plistlib.dumps({"sculta.wasm": zlib.compress(engine, 9)[2:-4]}, fmt=plistlib.FMT_BINARY)
catalog = dict(abi=1, arch=platform.machine(), team=sys.argv[2],
               url=url,
               size=len(archive), sha256=hashlib.sha256(archive).hexdigest(),
               files={"sculta.wasm": dict(size=len(engine), sha256=digest)})
out = Path(os.environ.get("SCULTA_OUTPUT", ".build/modules-sculta"))
(out / "download").mkdir(parents=True, exist_ok=True)
(out / "download/Sculta.orbit").write_bytes(archive)
(out / "Sculta.plist").write_bytes(plistlib.dumps(catalog))
