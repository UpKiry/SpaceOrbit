"""Check optional format declarations on the host and both Quick Look extensions."""
import hashlib
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import zipfile

types = {
    "CAD": {"org.iso.step", "org.iso.iges", "dev.spaceorbit.brep"},
    "3MF": {"org.3mf.3mf"},
    "Sculta": {"dev.spaceorbit.sculta"},
    "Scene": {"com.autodesk.fbx", "org.khronos.collada.digital-asset-exchange", "com.autodesk.3ds"},
    "Point Cloud": {"dev.spaceorbit.las", "dev.spaceorbit.laz", "dev.spaceorbit.pcd"},
    "G-code": {"dev.spaceorbit.gcode"},
    "glTF": {"org.khronos.gltf", "org.khronos.glb"},
}
assets = {"Point Cloud": "PointCloud", "G-code": "GCode"}
targets = ["SpaceOrbit", "SpatialPreview", "SpatialThumbnail"]


def check(target, info, modules, development=False):
    root = "dev.spaceorbit.development" if development else "dev.spaceorbit.app"
    group = ".dev.spaceorbit.development.modules" if development else ".dev.spaceorbit.modules"
    label = "SpaceOrbit Dev" if development else "SpaceOrbit"
    suffix = {"SpaceOrbit": "", "SpatialPreview": " 三维预览", "SpatialThumbnail": " 三维缩略图"}
    if info["CFBundleIdentifier"] != (root if target == "SpaceOrbit" else f"{root}.{target}"):
        sys.exit(f"{target}: wrong bundle identity")
    if info["CFBundleDisplayName"] != label + suffix[target]:
        sys.exit(f"{target}: wrong display name")
    if info.get("OrbitModuleGroup") != next(iter(modules.values()))["team"] + group:
        sys.exit(f"{target}: wrong module group")
    if info.get("OrbitModules") != modules:
        sys.exit(f"{target}: incorrect module catalogs")
    if target == "SpaceOrbit":
        declared = {t["UTTypeIdentifier"] for t in info["UTImportedTypeDeclarations"]}
    else:
        declared = set(info["NSExtension"]["NSExtensionAttributes"]["QLSupportedContentTypes"])
    for name in modules:
        missing = types[name] - declared
        if target != "SpaceOrbit" and name == "3MF":
            missing.update({"com.bambulab.3mf"} - declared)
        if missing:
            sys.exit(f"{target}: missing {missing}")
    print("OK", target, sorted(modules))


if sys.argv[1:2] == ["--assets"]:
    # Check the exact arguments passed to gh, including duplicates and extra paths.
    tag, *uploaded = sys.argv[2:]
    expected = [f"dist/SpaceOrbit-{tag}-arm64.zip", *(f"dist/{assets.get(name, name)}.orbit" for name in types)]
    if sorted(uploaded) != sorted(expected):
        sys.exit(f"Release assets must match {expected}, got {uploaded}")
    for asset in map(Path, uploaded):
        if asset.is_symlink() or not asset.is_file() or not asset.stat().st_size:
            sys.exit(f"Invalid release asset: {asset}")
elif len(sys.argv) == 1:
    # Exercise the same plist injection as a signed build, without signing or registration.
    catalog = Path(".build/checks-sculta/Sculta.plist")
    with tempfile.TemporaryDirectory() as temp:
        for target in targets:
            bundle = Path(temp) / (target + (".app" if target == "SpaceOrbit" else ".appex"))
            info = bundle / "Contents/Info.plist"
            info.parent.mkdir(parents=True)
            template = Path(f"Config/{target}.plist").read_text()
            for root, label in [("dev.spaceorbit.development", "SpaceOrbit Dev"), ("dev.spaceorbit.app", "SpaceOrbit")]:
                identifier = root if target == "SpaceOrbit" else f"{root}.{target}"
                info.write_text(template.replace("$(PRODUCT_BUNDLE_IDENTIFIER)", identifier)
                                .replace("$(ORBIT_DISPLAY_NAME)", label))
                permissions = bundle / "permissions"
                subprocess.run([sys.executable, "Scripts/configure-modules.py", bundle,
                                "Config/Sandbox.entitlements", permissions, catalog], check=True)
                actual = plistlib.loads(info.read_bytes())
                check(target, actual, {"Sculta": plistlib.loads(catalog.read_bytes())}, root.endswith(".development"))
                groups = plistlib.loads(permissions.read_bytes())["com.apple.security.application-groups"]
                if groups != [actual["OrbitModuleGroup"]]:
                    sys.exit(f"{target}: entitlements must allow only this build's module group")
else:
    archive, base = Path(sys.argv[1]), sys.argv[2]
    modules = {}
    for name in types:
        slug = assets.get(name, name).lower()
        file = assets.get(name, name)
        module = plistlib.loads(Path(f".build/modules-{slug}/{file}.plist").read_bytes())
        asset = (archive.parent / f"{file}.orbit").read_bytes()
        if (module["url"] != f"{base}/{file}.orbit" or len(asset) != module["size"]
                or hashlib.sha256(asset).hexdigest() != module["sha256"]):
            sys.exit(f"{name}: release asset does not match catalog")
        modules[name] = module
    with zipfile.ZipFile(archive) as package:
        for source in (Path("LICENSE"), Path("NOTICE"), Path("Docs/third-party-notices.md")):
            resource = f"SpaceOrbit.app/Contents/Resources/{source.name}"
            if package.read(resource) != source.read_bytes():
                sys.exit(f"App resource differs from source: {source.name}")
        for target in targets:
            prefix = "" if target == "SpaceOrbit" else f"PlugIns/{target}.appex/Contents/"
            info = package.read(f"SpaceOrbit.app/Contents/{prefix}Info.plist")
            check(target, plistlib.loads(info), modules)
