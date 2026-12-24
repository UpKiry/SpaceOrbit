"""Verify a GitHub draft or public prerelease against the signed candidate."""
import hashlib
import json
from pathlib import Path
import sys


def verify(release, tag, commit, mode, files):
    if mode not in ("draft", "prerelease") or release["draft"] is not (mode == "draft") or release["prerelease"] is not True:
        raise ValueError("Unexpected release visibility")
    if release["tag_name"] != tag or release["target_commitish"] != commit:
        raise ValueError("Release tag or target differs from candidate")
    local = {path.name: path for path in files}
    remote = {asset["name"]: asset for asset in release["assets"]}
    if len(remote) != len(release["assets"]) or len(local) != len(files) or local.keys() != remote.keys():
        raise ValueError(f"Release assets differ: expected {sorted(local)}, received {sorted(remote)}")
    for name, path in local.items():
        asset = remote[name]
        if asset["state"] != "uploaded" or asset["size"] != path.stat().st_size:
            raise ValueError(f"Incomplete upload: {name}")
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        if asset.get("digest") != f"sha256:{digest}":
            raise ValueError(f"Missing or incorrect SHA-256: {name}")


if __name__ == "__main__":
    response, tag, commit, mode, *files = sys.argv[1:]
    try:
        verify(json.loads(Path(response).read_text()), tag, commit, mode, list(map(Path, files)))
    except (ValueError, KeyError, OSError) as error:
        sys.exit(str(error))
    print(f"Verified {mode} {tag} and {len(files)} assets")
