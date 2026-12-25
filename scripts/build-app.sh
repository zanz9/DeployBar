#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release "$@"
products="$(swift build -c release --show-bin-path "$@")"
"$products/DeployBar" --self-test
bundle="${DEPLOYBAR_BUNDLE_PATH:-dist/DeployBar.app}"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
icons="$(mktemp -d)"
trap 'rm -rf "$icons"' EXIT
mkdir -p "$icons/DeployBar.iconset"
swift scripts/render-icon.swift "$icons/DeployBar.iconset"
iconutil -c icns "$icons/DeployBar.iconset" -o "$bundle/Contents/Resources/DeployBar.icns"
install -m 755 "$products/DeployBar" "$bundle/Contents/MacOS/DeployBar"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>DeployBar</string>
  <key>CFBundleIconFile</key><string>DeployBar.icns</string>
  <key>CFBundleIdentifier</key><string>app.deploybar.mac</string>
  <key>CFBundleName</key><string>DeployBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.7</string>
  <key>CFBundleVersion</key><string>8</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>LSMultipleInstancesProhibited</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
printf '%s\n' "$bundle"
