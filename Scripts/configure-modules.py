"""Configure staged bundles for the optional modules. Source plists declare Mesh only."""
from pathlib import Path
import platform
import plistlib
import sys

MODULES = {
    "Sculta": {
        "abi": 1,
        "library": "sculta.wasm",
        "types": [("dev.spaceorbit.sculta", "Sculta Model", ["sculta"], None)],
        "appExtras": [],
    },
    "CAD": {
        "abi": 2,
        "library": "libOrbitCAD.dylib",
        "types": [
            ("org.iso.step", "STEP", ["step", "stp"], None),
            ("org.iso.iges", "IGES", ["iges", "igs"], None),
            ("dev.spaceorbit.brep", "Open CASCADE BREP", ["brep"], None),
        ],
        "appExtras": ["com.bambulab.step"],
    },
    "3MF": {
        "abi": 1,
        "library": "libOrbitThreeMF.dylib",
        "types": [("org.3mf.3mf", "3MF Model", ["3mf"], ["model/3mf"])],
        "appExtras": ["com.bambulab.3mf"],
    },
    "Scene": {
        "abi": 1, "library": "libOrbitScene.dylib",
        "types": [
            ("com.autodesk.fbx", "FBX", ["fbx"], None),
            ("org.khronos.collada.digital-asset-exchange", "COLLADA", ["dae"], None),
            ("com.autodesk.3ds", "3DS", ["3ds"], None),
        ], "appExtras": [],
    },
    "Point Cloud": {
        "abi": 1, "library": "libOrbitPointCloud.dylib",
        "types": [
            ("dev.spaceorbit.las", "LAS", ["las"], None),
            ("dev.spaceorbit.laz", "LAZ", ["laz"], None),
            ("dev.spaceorbit.pcd", "Point Cloud Data", ["pcd"], None),
        ], "appExtras": [],
    },
    "G-code": {
        "abi": 1, "library": "libOrbitGCode.dylib",
        "types": [("dev.spaceorbit.gcode", "G-code", ["gcode", "gco"], None)],
        "appExtras": [],
    },
    "glTF": {
        "abi": 2,
        "library": "libOrbitGLTF.dylib",
        "types": [
            ("org.khronos.gltf", "glTF", ["gltf"], ["model/gltf+json"]),
            ("org.khronos.glb", "glTF Binary", ["glb"], ["model/gltf-binary"]),
        ],
        "appExtras": [],
    },
}

def extend_unique(values, items):
    for item in items:
        if item not in values:
            values.append(item)

bundle, entitlements, destination, *catalogs = map(Path, sys.argv[1:])
plist = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
permissions = plistlib.loads(entitlements.read_bytes())
modules = {}
for catalog in catalogs:
    config = plistlib.loads(catalog.read_bytes())
    files = config.get("files", {})
    names = [name for name, spec in MODULES.items() if spec["library"] in files]
    if len(names) != 1:
        raise ValueError("Catalog does not identify exactly one module: " + str(catalog))
    name = names[0]
    spec = MODULES[name]
    if config.get("arch") != platform.machine() or config.get("abi") != spec["abi"]:
        raise ValueError(name + " catalog incompatible with this build")
    if name in modules:
        raise ValueError("Duplicate module catalog: " + name)
    modules[name] = config
if not modules:
    raise ValueError("No module catalogs")
teams = {config["team"] for config in modules.values()}
if len(teams) != 1:
    raise ValueError("Module catalogs must use one team")
if bundle.suffix == ".appex":
    if bundle.name == "SpatialPreview.appex" and "glTF" in modules:
        permissions["com.apple.security.files.bookmarks.app-scope"] = True
    types = plist["NSExtension"]["NSExtensionAttributes"]["QLSupportedContentTypes"]
    for name in sorted(modules):
        spec = MODULES[name]
        extend_unique(types, [entry[0] for entry in spec["types"]] + spec["appExtras"])
else:
    permissions["com.apple.security.network.client"] = True
    declarations = plist.setdefault("UTImportedTypeDeclarations", [])
    declared = {item.get("UTTypeIdentifier") for item in declarations}
    for name in sorted(modules):
        for identifier, label, suffixes, mime in MODULES[name]["types"]:
            if identifier in declared:
                continue
            tags = {"public.filename-extension": suffixes}
            if mime:
                tags["public.mime-type"] = mime
            declarations.append(dict(UTTypeConformsTo=["public.data"], UTTypeDescription=label,
                                     UTTypeIdentifier=identifier, UTTypeTagSpecification=tags))
            declared.add(identifier)
suffix = "." + bundle.stem if bundle.suffix == ".appex" else ""
groups = {
    "dev.spaceorbit.app" + suffix: ".dev.spaceorbit.modules",
    "dev.spaceorbit.development" + suffix: ".dev.spaceorbit.development.modules",
}
identifier = plist["CFBundleIdentifier"]
if identifier not in groups:
    raise ValueError("Unexpected SpaceOrbit bundle identifier: " + identifier)
group = next(iter(teams)) + groups[identifier]
permissions["com.apple.security.application-groups"] = [group]
plist["OrbitModuleGroup"] = group
plist["OrbitModules"] = modules
(bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(plist))
destination.write_bytes(plistlib.dumps(permissions))
