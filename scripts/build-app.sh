#!/bin/bash
# Builds "build/Grammar Helper.app".
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
app="build/Grammar Helper.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/GrammarHelper "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
codesign --force --sign - "$app"
echo "Built $app"
