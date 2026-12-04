#!/bin/bash
# Builds PIDLab.app into dist/. Run from anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP="dist/PIDLab.app"
BIN=".build/${CONFIG}/PIDLab"

echo "→ Building ($CONFIG)…"
swift build -c "$CONFIG"

echo "→ Assembling app bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PIDLab"

# SwiftPM resources
if [ -d ".build/${CONFIG}/PIDLab_PIDLab.bundle" ]; then
  cp -R ".build/${CONFIG}/PIDLab_PIDLab.bundle" "$APP/Contents/Resources/"
fi

# Icon
if [ ! -f Sources/PIDLab/Resources/AppIcon.icns ]; then
  echo "→ Generating AppIcon.icns…"
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  SRC="Sources/PIDLab/Resources/AppIcon-1024.png"
  for size in 16 32 64 128 256 512 1024; do
    sips -z "$size" "$size" "$SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    if [ "$size" -le 512 ]; then
      double=$((size * 2))
      sips -z "$double" "$double" "$SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    fi
  done
  iconutil -c icns "$ICONSET" -o Sources/PIDLab/Resources/AppIcon.icns
fi
cp Sources/PIDLab/Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PID Lab</string>
  <key>CFBundleDisplayName</key><string>PID Lab</string>
  <key>CFBundleExecutable</key><string>PIDLab</string>
  <key>CFBundleIdentifier</key><string>com.dereklab.pidlab</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Betaflight Blackbox Log</string>
      <key>CFBundleTypeExtensions</key>
      <array><string>bbl</string><string>bfl</string></array>
      <key>CFBundleTypeRole</key><string>Viewer</string>
    </dict>
  </array>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "✓ Built $APP"
