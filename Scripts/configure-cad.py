"""Configure only staged bundles. Source plists stay Mesh-only."""
from pathlib import Path
import plistlib
import sys
import platform

bundle, entitlements, destination, catalog = map(Path, sys.argv[1:])
config = plistlib.loads(catalog.read_bytes())
if config["arch"] != platform.machine() or config["abi"] != 2 or "libOrbitCAD.dylib" not in config["files"]:
    raise ValueError("CAD catalog incompatible with this build")
info = bundle / "Contents/Info.plist"
plist = plistlib.loads(info.read_bytes())
permissions = plistlib.loads(entitlements.read_bytes())
permissions["com.apple.security.application-groups"] = [config["team"] + ".dev.spaceorbit.modules"]
formats = [("org.iso.step", "STEP", ["step", "stp"]),
           ("org.iso.iges", "IGES", ["iges", "igs"]),
           ("dev.spaceorbit.brep", "Open CASCADE BREP", ["brep"])]
if bundle.suffix == ".appex":
    types = plist["NSExtension"]["NSExtensionAttributes"]["QLSupportedContentTypes"]
    types.extend([f[0] for f in formats] + ["com.bambulab.step"])
else:
    permissions["com.apple.security.network.client"] = True
    for identifier, label, suffixes in formats:
        plist["UTImportedTypeDeclarations"].append(dict(
            UTTypeConformsTo=["public.data"], UTTypeDescription=label,
            UTTypeIdentifier=identifier,
            UTTypeTagSpecification={"public.filename-extension": suffixes}))
plist["OrbitCAD"] = config
info.write_bytes(plistlib.dumps(plist))
destination.write_bytes(plistlib.dumps(permissions))
