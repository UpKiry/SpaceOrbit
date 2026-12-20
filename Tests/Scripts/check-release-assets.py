"""Compare a GitHub release response with the exact local upload list."""
import json
from pathlib import Path
import sys

release = json.loads(Path(sys.argv[1]).read_text())
local = {Path(name).name: Path(name).stat().st_size for name in sys.argv[2:]}
remote = {asset["name"]: asset["size"] for asset in release["assets"]}
if len(remote) != len(release["assets"]) or len(local) != len(sys.argv[2:]) or remote != local:
    sys.exit(f"Release assets differ: expected {local}, received {remote}")
if any(asset.get("state") != "uploaded" for asset in release["assets"]):
    sys.exit("Release contains an incomplete upload")
print("Release assets verified")
