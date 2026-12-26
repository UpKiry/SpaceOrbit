#!/bin/bash
# Build and register only the validated development bundle at its stable path.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
output="$PWD/.build/Development"
mkdir -p "$output"
stage=$(mktemp -d "$PWD/.build/.package.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/SpaceOrbit.app"
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ && !/CSSMERR/ {print $2}')
    if [[ ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
        echo "Specify one valid Apple Development fingerprint with SIGN_IDENTITY." >&2
        exit 1
    fi
fi
# Only the signed release archive uses the public identity. Local builds stay isolated.
bundle_id=dev.spaceorbit.development
display_name="SpaceOrbit Dev"
if [[ -n "${ORBIT_ARCHIVE:-}" ]]; then
    bundle_id=dev.spaceorbit.app
    display_name=SpaceOrbit
fi
build() {
    local name="$1" bundle="$2" identifier="$3"
    shift 3
    mkdir -p "$bundle/Contents/MacOS"
    sed -e "s/\$(ORBIT_DISPLAY_NAME)/$display_name/g" -e "s/\$(PRODUCT_NAME)/$name/g" -e "s/\$(PRODUCT_MODULE_NAME)/$name/g" \
        -e "s/\$(EXECUTABLE_NAME)/$name/g" -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$identifier/g" \
        -e 's/$(MACOSX_DEPLOYMENT_TARGET)/14.0/g' "Config/$name.plist" > "$bundle/Contents/Info.plist"
    plutil -lint "$bundle/Contents/Info.plist"
    swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
        -module-cache-path "$PWD/.build/modules" -module-name "$name" \
        Sources/Shared/Core/*.swift "$@" -o "$bundle/Contents/MacOS/$name"
    if [[ "$name" == SpatialPreview ]]; then
        mkdir -p "$bundle/Contents/Resources"
        cp Docs/Design/Logo{,-Light}.svg "$bundle/Contents/Resources/"
        cp -R Sources/QuickLook/Preview/DisplayModes "$bundle/Contents/Resources/"
    fi
    if [[ "$name" == SpaceOrbit ]]; then
        local icon_info="$stage/AppIcon-info.plist"
        mkdir -p "$bundle/Contents/Resources"
        cp LICENSE NOTICE Docs/third-party-notices.md "$bundle/Contents/Resources/"
        if [[ -z "${ORBIT_ARCHIVE:-}" ]]; then
            local module_resources="$bundle/Contents/Resources/Modules"
            mkdir -p "$module_resources"
            local module_spec module_name module_variable module_catalog
            for module_spec in \
                "CAD:CAD_CATALOG:CAD" "3MF:THREEMF_CATALOG:3MF" "Sculta:SCULTA_CATALOG:Sculta" \
                "glTF:GLTF_CATALOG:glTF" "Scene:SCENE_CATALOG:Scene" \
                "Point Cloud:POINTCLOUD_CATALOG:PointCloud" "G-code:GCODE_CATALOG:GCode"; do
                module_name="${module_spec%%:*}"
                module_spec="${module_spec#*:}"
                module_variable="${module_spec%%:*}"
                module_archive="${module_spec#*:}"
                module_catalog="${!module_variable:-}"
                [[ -n "$module_catalog" ]] || continue
                cp "$(dirname "$module_catalog")/download/$module_archive.orbit" "$module_resources/$module_archive.orbit"
            done
        fi
        xcrun actool --output-format human-readable-text --errors --warnings --notices \
            --output-partial-info-plist "$icon_info" --app-icon AppIcon \
            --minimum-deployment-target 14.0 --platform macosx --target-device mac \
            --compile "$bundle/Contents/Resources" Sources/App/AppIcon.icon Sources/App/Brand.xcassets
        python3 - "$bundle/Contents/Info.plist" "$icon_info" <<'PYICON'
import plistlib
import sys
from pathlib import Path

info, icon = map(Path, sys.argv[1:])
with info.open("rb") as source:
    values = plistlib.load(source)
with icon.open("rb") as source:
    values.update(plistlib.load(source))
with info.open("wb") as output:
    plistlib.dump(values, output)
PYICON
    fi
    local permissions="Config/Sandbox.entitlements"
    if [[ -n "${CAD_CATALOG:-}" || -n "${THREEMF_CATALOG:-}" || -n "${SCULTA_CATALOG:-}" || -n "${GLTF_CATALOG:-}" || -n "${SCENE_CATALOG:-}" || -n "${POINTCLOUD_CATALOG:-}" || -n "${GCODE_CATALOG:-}" ]]; then
        local catalogs=()
        [[ -n "${CAD_CATALOG:-}" ]] && catalogs+=("$CAD_CATALOG")
        [[ -n "${THREEMF_CATALOG:-}" ]] && catalogs+=("$THREEMF_CATALOG")
        [[ -n "${SCULTA_CATALOG:-}" ]] && catalogs+=("$SCULTA_CATALOG")
        [[ -n "${GLTF_CATALOG:-}" ]] && catalogs+=("$GLTF_CATALOG")
        [[ -n "${SCENE_CATALOG:-}" ]] && catalogs+=("$SCENE_CATALOG")
        [[ -n "${POINTCLOUD_CATALOG:-}" ]] && catalogs+=("$POINTCLOUD_CATALOG")
        [[ -n "${GCODE_CATALOG:-}" ]] && catalogs+=("$GCODE_CATALOG")
        permissions="$stage/$name.entitlements"
        python3 Scripts/configure-modules.py "$bundle" Config/Sandbox.entitlements "$permissions" "${catalogs[@]}"
    fi
    codesign --force --sign "$identity" --options runtime --entitlements "$permissions" "$bundle"
    # Static verification alone can pass with a revoked development certificate.
    local prefix="$stage/$name-cert"
    codesign -d --extract-certificates="$prefix" "$bundle"
    security verify-cert -c "${prefix}0" -c "${prefix}1" -p codeSign -R ocsp -R require
}

for kind in Preview Thumbnail; do
    name="Spatial$kind"
    build "$name" "$app/Contents/PlugIns/$name.appex" "$bundle_id.$name" \
        -application-extension -Xlinker -e -Xlinker _NSExtensionMain Sources/Shared/Spatial/*.swift Sources/QuickLook/"$kind"/*.swift
done
build SpaceOrbit "$app" "$bundle_id" Sources/App/*.swift
codesign --verify --deep --strict --verbose=2 "$app"
# Archive without replacing or launching the active development copy.
if [[ -n "${ORBIT_ARCHIVE:-}" ]]; then
    [[ ! -e "$ORBIT_ARCHIVE" ]] || { echo "Archive already exists" >&2; exit 1; }
    ditto -c -k --keepParent "$app" "$ORBIT_ARCHIVE"
    exit 0
fi
# Publish only after all validations pass. Keep the old build on failure.
target="$output/SpaceOrbit.app"
if [[ -e "$target" ]]; then
    [[ ! -L "$target" && "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$target/Contents/Info.plist")" == "$bundle_id" ]]
    mv "$target" "$stage/previous"
fi
if ! mv "$app" "$target"; then
    if [[ -d "$stage/previous" ]]; then
        mv "$stage/previous" "$target" || { trap - EXIT; echo "Previous build: $stage/previous" >&2; }
    fi
    exit 1
fi
# Replacing the entire bundle can remove both PlugInKit registrations.
# Let macOS rediscover the signed host without changing user preferences.
open -g "$target"
# All-versions and duplicate listings can include shadowed extensions.
for attempt in {1..20}; do
    entries=$(pluginkit -m -v 2>/dev/null || true)
    if grep -F "$bundle_id.SpatialPreview(" <<< "$entries" | grep -Fq "$target/Contents/PlugIns/SpatialPreview.appex" &&
       grep -F "$bundle_id.SpatialThumbnail(" <<< "$entries" | grep -Fq "$target/Contents/PlugIns/SpatialThumbnail.appex"; then
        echo "$target"
        exit 0
    fi
    sleep 0.5
done
echo "Build succeeded but Quick Look registration is incomplete: $target" >&2
exit 1
