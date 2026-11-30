#!/bin/bash
# Build FilamentTags and wrap it in a proper .app bundle, so it has a bundle
# identifier (no "missing main bundle identifier" warning) and its window shows.
set -euo pipefail
cd "$(dirname "$0")"

APP="FilamentTags.app"
BIN_DIR="$(swift build -c release --show-bin-path)"
swift build -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# App icon: build the .icns from the iconset with Apple's own tool, falling
# back to the pre-built one shipped in Icon/.
if command -v iconutil >/dev/null 2>&1 && iconutil -c icns Icon/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null; then
  :
else
  cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

cp "$BIN_DIR/FilamentTags" "$APP/Contents/MacOS/FilamentTags"
# The SwiftPM resource bundle (holds index.json) sits next to the binary; keep
# it next to the binary inside the app so the loader finds it.
if [ -d "$BIN_DIR/FilamentTags_FilamentTags.bundle" ]; then
  cp -R "$BIN_DIR/FilamentTags_FilamentTags.bundle" "$APP/Contents/MacOS/"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Filament Tags</string>
  <key>CFBundleDisplayName</key><string>Filament Tags</string>
  <key>CFBundleIdentifier</key><string>com.filamenttags.app</string>
  <key>CFBundleExecutable</key><string>FilamentTags</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Nudge Finder/Dock to pick up the (new) icon.
touch "$APP"

echo "Built $APP"
echo "Run it with:  open $APP"
