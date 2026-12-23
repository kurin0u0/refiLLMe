#!/bin/bash
# Builds refiLLMe.app and refiLLMe.zip in build/. Runs on a Mac with the Swift toolchain, Xcode is not needed.
# SIGN_IDENTITY picks a signing certificate; without it the app is signed ad hoc.
set -euo pipefail
cd "$(dirname "$0")/../.."

version=$(tr -d '[:space:]' < VERSION)
build=${BUILD_NUMBER:-$(git rev-list --count HEAD)}
flags=(-c release --arch arm64 --product refiLLMe)

swift build "${flags[@]}"
binary="$(swift build "${flags[@]}" --show-bin-path)/refiLLMe"

app=build/refiLLMe.app
rm -rf "$app" build/refiLLMe.zip
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/refiLLMe"
cp -R Resources/*.lproj "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$app/Contents/Info.plist"

plutil -lint "$app/Contents/Info.plist" "$app"/Contents/Resources/*.lproj/*.strings
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --verbose=2 "$app"
ditto -c -k --keepParent "$app" build/refiLLMe.zip
echo "Built $app, version $version ($build)"
