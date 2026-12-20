#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p .build
swiftc -swift-version 5 -module-cache-path "$PWD/.build/modules" Modules/GCode/Bridge.swift Tests/Checks/GCode/main.swift -o .build/check-gcode
.build/check-gcode
