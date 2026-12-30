#!/bin/bash
# Builds dist/FLAC Covers.app (Intel + Apple silicon) and the flaccovers command.
# Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

APP="dist/FLAC Covers.app"
rm -rf build "$APP"
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

compile() { # arch, output name, sources...
    local arch=$1 name=$2; shift 2
    swiftc -O -swift-version 5 -target "$arch-apple-macosx14.0" -module-name "$name" "$@" -o "build/$name-$arch"
}

pids=()
for arch in x86_64 arm64; do
    compile $arch FLACCovers -parse-as-library Sources/Core/*.swift Sources/App/*.swift & pids+=($!)
    compile $arch flaccovers_cli Sources/Core/*.swift Sources/CLI/main.swift & pids+=($!)
done
swiftc Resources/MakeIcon.swift -o build/makeicon & pids+=($!)
status=0
for pid in "${pids[@]}"; do wait "$pid" || status=1; done
[ $status -eq 0 ] || exit 1

lipo -create build/FLACCovers-* -output "$APP/Contents/MacOS/FLACCovers"
lipo -create build/flaccovers_cli-* -output dist/flaccovers
build/makeicon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - dist/flaccovers
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built: $APP"
