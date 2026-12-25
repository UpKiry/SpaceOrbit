"""Build the unsigned arm64 check package without replacing the Finder development app."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
PROJECT = ["xcodebuild", "-project", "SpaceOrbit.xcodeproj"]
LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
TARGETS = {"SpaceOrbit": "", "SpatialPreview": ".SpatialPreview", "SpatialThumbnail": ".SpatialThumbnail"}


def check_settings(configuration, signed):
    # Xcode registers even unsigned applications. Check the resolved settings before building.
    command = PROJECT + ["-alltargets", "-configuration", configuration, "-showBuildSettings", "-json"]
    if not signed:
        command.append("CODE_SIGNING_ALLOWED=NO")
    variant = "Development" if signed else "Verification"
    seen = set()
    for entry in json.loads(subprocess.check_output(command)):
        target = entry["target"]
        settings = entry["buildSettings"]
        expected = {
            "PRODUCT_BUNDLE_IDENTIFIER": f"dev.spaceorbit.{variant.lower()}{TARGETS[target]}",
            "CONFIGURATION_BUILD_DIR": str(ROOT / ".build" / variant),
            "ORBIT_DISPLAY_NAME": "SpaceOrbit Dev" if signed else "SpaceOrbit Check",
        }
        for key, value in expected.items():
            if settings.get(key) != value:
                raise SystemExit(f"{configuration} {target}: expected {key}={value}, got {settings.get(key)}")
        seen.add(target)
    if seen != TARGETS.keys():
        raise SystemExit(f"Missing Xcode targets: {TARGETS.keys() - seen}")
    print(f"OK {configuration} {variant}", flush=True)


def check_app(app):
    for name, suffix in TARGETS.items():
        contents = app / "Contents"
        if suffix:
            contents = contents / "PlugIns" / f"{name}.appex" / "Contents"
        info = plistlib.loads((contents / "Info.plist").read_bytes())
        if info["CFBundleIdentifier"] != "dev.spaceorbit.verification" + suffix:
            raise SystemExit(f"Unexpected verification identifier for {name}")
        if "OrbitModules" in info or "OrbitModuleGroup" in info:
            raise SystemExit(f"Unexpected module configuration in verification target {name}")
        if info["LSMinimumSystemVersion"] != "14.0":
            raise SystemExit(f"Unexpected deployment target for {name}")
        if subprocess.check_output(["lipo", "-archs", contents / "MacOS" / name], text=True).strip() != "arm64":
            raise SystemExit(f"Expected arm64 for {name}")
        if not suffix and (info["CFBundleIconName"] != "AppIcon" or info["CFBundleDisplayName"] != "SpaceOrbit Check"):
            raise SystemExit("Incorrect host icon or display name")
    for name in ("LICENSE", "NOTICE", "third-party-notices.md", "AppIcon.icns", "Assets.car"):
        if not (app / "Contents" / "Resources" / name).stat().st_size:
            raise SystemExit(f"Empty resource: {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Also save a verification ZIP for CI")
    args = parser.parse_args()
    if args.archive:
        args.archive = args.archive.absolute()
        if args.archive.exists() or args.archive.is_symlink():
            parser.error(f"Archive already exists: {args.archive}")
    os.chdir(ROOT)
    for configuration in ("Debug", "Release"):
        for signed in (True, False):
            check_settings(configuration, signed)
    with tempfile.TemporaryDirectory(prefix="spaceorbit-check-") as tmp:
        products = Path(tmp) / "products"
        app = products / "SpaceOrbit.app"
        try:
            subprocess.run(PROJECT + ["-target", "SpaceOrbit", "-configuration", "Release", "ARCHS=arm64",
                                      "CODE_SIGNING_ALLOWED=NO", f"CONFIGURATION_BUILD_DIR={products}",
                                      f"SYMROOT={tmp}/sym", f"OBJROOT={tmp}/obj", "build"], check=True)
            check_app(app)
            if args.archive:
                subprocess.run(["ditto", "-c", "-k", "--keepParent", app, args.archive], check=True)
        finally:
            # Remove only the registration created inside this invocation's private directory.
            if app.is_dir() and not app.is_symlink():
                subprocess.run([LSREGISTER, "-u", app], check=True)


if __name__ == "__main__":
    main()
