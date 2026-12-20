#!/bin/bash
# Use the newest stable Xcode 26 installed on the hosted runner.
set -euo pipefail
developer=$(python3 - <<'PY'
from pathlib import Path
import re
versions = {}
for app in Path("/Applications").glob("Xcode_26*.app"):
    if re.fullmatch(r"Xcode_26(\.\d+)*", app.stem):
        versions[tuple(map(int, app.stem[6:].split(".")))] = app
if not versions:
    raise SystemExit("No stable Xcode 26 on this runner")
print(versions[max(versions)] / "Contents/Developer")
PY
)
export DEVELOPER_DIR="$developer"
version=$(xcodebuild -version)
echo "$version"
echo "$version" | grep -Eq '^Xcode 26([.]|$)'
echo "DEVELOPER_DIR=$developer" >> "$GITHUB_ENV"
