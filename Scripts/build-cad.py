"""Build a private CAD bridge and sign its local dependency closure."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

output = Path(sys.argv[1])
identity = sys.argv[2] or "-"
brew = shutil.which("brew") or "/opt/homebrew/bin/brew"
prefix = Path(subprocess.check_output([brew, "--prefix"], text=True).strip())
occt = prefix / "opt/opencascade"
run = subprocess.check_call

def package(stage):
    bridge = stage / "libOrbitCAD.dylib"
    run(["xcrun", "clang++", "-std=c++17", "-O2", "-dynamiclib", "-fapplication-extension",
         "-I" + str(occt / "include/opencascade"), "-L" + str(occt / "lib"),
         "CAD/CAD.cpp", "-lTKDESTEP", "-lTKDEIGES", "-lTKMesh", "-lTKBRep", "-lTKTopAlgo",
         "-lTKMath", "-lTKXSBase", "-lTKernel", "-Wl,-headerpad_max_install_names",
         "-o", bridge])
    pending = [bridge]
    while pending:
        lib = pending.pop()
        changes = ["-id", "@loader_path/" + lib.name]
        lines = subprocess.check_output(["otool", "-L", lib], text=True).splitlines()
        for line in lines[2:]:
            dep = line.strip().split(" (compatibility")[0]
            if dep.startswith(("/usr/lib/", "/System/")):
                continue
            name = Path(dep).name
            source = Path(dep)
            if dep.startswith(("@rpath/", "@loader_path/")):
                source = occt / "lib" / name
                if not source.exists():
                    source = prefix / "lib" / name
            if not source.resolve().is_relative_to(prefix):
                raise ValueError(dep)
            dest = stage / name
            if not dest.exists():
                shutil.copyfile(source, dest)
                pending.append(dest)
            changes.extend(["-change", dep, "@loader_path/" + name])
        run(["install_name_tool", *changes, lib])
        run(["codesign", "--force", "--options", "runtime", "--sign", identity, lib])
    output.mkdir(parents=True, exist_ok=True)
    for lib in stage.iterdir():
        shutil.copy2(lib, output / lib.name)

with tempfile.TemporaryDirectory() as directory:
    package(Path(directory))
