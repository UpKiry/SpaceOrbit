import platform
from pathlib import Path
import subprocess
import sys

out, identity = Path(sys.argv[1]), sys.argv[2]
out.mkdir(parents=True, exist_ok=True)
library = out / "libOrbitGCode.dylib"
subprocess.run(["xcrun", "swiftc", "-O", "-swift-version", "5", "-target",
                platform.machine() + "-apple-macosx14.0", "-emit-library", "-module-name", "OrbitGCode",
                "-application-extension", "-Xlinker", "-install_name", "-Xlinker",
                "@loader_path/libOrbitGCode.dylib", "Modules/GCode/Bridge.swift", "-o", str(library)], check=True)
subprocess.run(["codesign", "--force", "--sign", identity, "--options", "runtime", str(library)], check=True)
