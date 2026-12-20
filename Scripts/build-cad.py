"""Build the CAD bridge against the self-built OCCT and sign its local dependency closure."""
from pathlib import Path
import os
import re
import shutil
import subprocess
import sys
import tempfile

MIN_MACOS = (14, 0, 0)
repo = Path(__file__).resolve().parent.parent
output = Path(sys.argv[1])
identity = sys.argv[2] or "-"
prefix = Path(os.environ.get("OCCT_PREFIX", repo / ".build/occt/install")).resolve()
occt = prefix
if not (occt / "include/opencascade/STEPControl_Reader.hxx").is_file():
    sys.exit("Missing OCCT 7.9.3 at %s; run bash Scripts/build-occt.sh first" % prefix)
run = subprocess.check_call


def minimum_macos(path):
    text = subprocess.check_output(["otool", "-l", path], text=True)
    match = re.search(r"^\s*minos (\d+(?:\.\d+)*)\s*$", text, re.M)
    if not match:
        raise ValueError("No macOS minimum version in " + str(path))
    parts = tuple(int(part) for part in match.group(1).split("."))
    return parts + (0,) * (3 - len(parts))


def package(stage):
    bridge = stage / "libOrbitCAD.dylib"
    run(["xcrun", "clang++", "-std=c++17", "-O2", "-dynamiclib", "-fapplication-extension",
         "-mmacosx-version-min=%d.%d" % MIN_MACOS[:2],
         "-I" + str(occt / "include/opencascade"), "-L" + str(occt / "lib"),
         "Modules/CAD/CAD.cpp", "-lTKDESTEP", "-lTKDEIGES", "-lTKMesh", "-lTKBRep", "-lTKTopAlgo",
         "-lTKXCAF", "-lTKLCAF", "-lTKCAF", "-lTKCDF",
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
    for lib in stage.iterdir():
        required = minimum_macos(lib)
        if required > MIN_MACOS:
            raise ValueError("%s requires macOS %s" % (lib.name, ".".join(map(str, required))))
    output.mkdir(parents=True, exist_ok=True)
    for old in output.glob("*.dylib"):
        old.unlink()
    for lib in stage.iterdir():
        shutil.copy2(lib, output / lib.name)


with tempfile.TemporaryDirectory() as directory:
    package(Path(directory))
