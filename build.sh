#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=build/Glaslicht.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/module-cache
export MACOSX_DEPLOYMENT_TARGET=13.0
xcrun swiftc -O -module-cache-path build/module-cache Sources/Glaslicht.swift -o "$app/Contents/MacOS/Glaslicht"
cp Resources/Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/"
xattr -cr "$app"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
