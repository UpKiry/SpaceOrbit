#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

missing=()
use_catalog() {
    local variable="$1" packaged="$2"
    local catalog="${!variable:-}"
    if [[ -z "$catalog" ]]; then
        catalog="$packaged"
        local fallback=".build/catalog-source/${packaged##*/}"
        if [[ ! -f "$catalog" && -f "$fallback" ]]; then
            catalog="$fallback"
        fi
    fi
    if [[ -f "$catalog" && -r "$catalog" ]]; then
        export "$variable=$catalog"
    else
        missing+=("$catalog")
    fi
}

use_catalog CAD_CATALOG .build/modules-cad/CAD.plist
use_catalog THREEMF_CATALOG .build/modules-3mf/3MF.plist
use_catalog SCULTA_CATALOG .build/modules-sculta/Sculta.plist
use_catalog GLTF_CATALOG .build/modules-gltf/glTF.plist
use_catalog SCENE_CATALOG .build/modules-scene/Scene.plist
use_catalog POINTCLOUD_CATALOG .build/modules-pointcloud/PointCloud.plist
use_catalog GCODE_CATALOG .build/modules-gcode/GCode.plist

if (( ${#missing[@]} > 0 )); then
    printf '缺少或无法读取官方模块清单：\n' >&2
    printf '  %s\n' "${missing[@]}" >&2
    printf '请按 Docs/development.md 的「更新唯一的开发构建」准备清单后重试。\n' >&2
    exit 1
fi

exec /bin/bash Scripts/build-local.sh
