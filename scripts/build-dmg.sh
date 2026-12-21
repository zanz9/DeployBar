#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
tmp="$(mktemp -d)"
cleanup() {
  hdiutil detach "$tmp/mount" -quiet 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT
stage="$tmp/stage"
app="$stage/DeployBar.app"
mkdir -p "$stage" "$tmp/mount"
DEPLOYBAR_BUNDLE_PATH="$app" ./scripts/build-app.sh
ln -s /Applications "$stage/Applications"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
arch=$(lipo -archs "$app/Contents/MacOS/DeployBar")
[[ "$arch" == "arm64" ]]
out="$PWD/dist/DeployBar-$version-macos-arm64.dmg"
hdiutil create -ov -volname "DeployBar" -srcfolder "$stage" -format UDZO "$out"
hdiutil verify "$out"
hdiutil attach "$out" -readonly -nobrowse -mountpoint "$tmp/mount" -quiet
mounted="$tmp/mount/DeployBar.app"
[[ -L "$tmp/mount/Applications" ]]
codesign --verify --strict "$mounted"
icon=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIconFile' "$mounted/Contents/Info.plist")
[[ "$icon" == "DeployBar.icns" && -s "$mounted/Contents/Resources/$icon" ]]
iconutil -c iconset "$mounted/Contents/Resources/$icon" -o "$tmp/Verified.iconset"
cp "$tmp/Verified.iconset/icon_256x256@2x.png" "$PWD/dist/DeployBar-icon-preview.png"
"$mounted/Contents/MacOS/DeployBar" --self-test
(cd dist && shasum -a 256 "$(basename "$out")" > "$(basename "$out").sha256")
printf 'Verified release: %s\n' "$out"
