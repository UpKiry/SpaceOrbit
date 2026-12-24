#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

app=".build/Development/SpaceOrbit.app"
if [[ -L .build || -L .build/Development || -L "$app" ]]; then
    printf '开发版路径包含符号链接，已停止。\n' >&2
    exit 1
fi
if [[ ! -e "$app" ]]; then
    printf '当前没有本地开发版。\n'
    exit 0
fi
if [[ ! -d "$app" || "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null)" != dev.spaceorbit.development ]]; then
    printf '无法确认这是 SpaceOrbit 开发版，已停止：%s\n' "$app" >&2
    exit 1
fi

if command -v trash >/dev/null 2>&1; then
    trash "$PWD/$app"
else
    destination=$(mktemp -d "$HOME/.Trash/SpaceOrbit-development.XXXXXXXX")
    if ! /bin/mv "$app" "$destination/"; then
        rmdir "$destination"
        exit 1
    fi
fi
printf '已将旧开发版移到废纸篓。双击 Build-Local.command 可重新构建。\n'
