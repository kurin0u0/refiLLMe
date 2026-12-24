#!/bin/bash
# Builds refiLLMe.app and refiLLMe.zip in build/. Runs on a Mac with the Swift toolchain, Xcode is not needed.
# SIGN_IDENTITY picks a signing certificate; without it the app is signed ad hoc.
set -euo pipefail
cd "$(dirname "$0")/../.."

version=$(tr -d '[:space:]' < VERSION)
build=${BUILD_NUMBER:-$(git rev-list --count HEAD)}

app=build/refiLLMe.app
rm -rf "$app" build/refiLLMe.zip
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# One app for Apple silicon and Intel. Asking `swift build` for both at once needs Xcode, so build twice and join.
binaries=()
for arch in arm64 x86_64; do
    flags=(-c release --arch "$arch" --product refiLLMe)
    swift build "${flags[@]}"
    binaries+=("$(swift build "${flags[@]}" --show-bin-path)/refiLLMe")
done
lipo -create -output "$app/Contents/MacOS/refiLLMe" "${binaries[@]}"

cp -R Resources/*.lproj Resources/AppIcon.icns Resources/Characters Resources/TeaHouse "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$app/Contents/Info.plist"

plutil -lint "$app/Contents/Info.plist" "$app"/Contents/Resources/*.lproj/*.strings
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --verbose=2 "$app"
ditto -c -k --keepParent "$app" build/refiLLMe.zip
echo "Built $app, version $version ($build)"
