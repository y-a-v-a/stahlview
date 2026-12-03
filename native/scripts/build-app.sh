#!/bin/bash
# Builds StahlView.app: the release binary, the map data, and an icon the renderer draws itself.
#   native/scripts/build-app.sh [output directory]      (default: native/build)
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/.." && pwd)"
out="${1:-$here/build}"
app="$out/Stahl View.app"
version="1.0.0"

cd "$here"
swift build -c release
bin="$(swift build -c release --show-bin-path)/StahlView"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/data"
cp "$bin" "$app/Contents/MacOS/StahlView"
cp "$repo"/data/*.bin "$repo/data/meta.json" "$app/Contents/Resources/data/"
cp "$repo/LICENSE" "$app/Contents/Resources/"

# the icon: the view itself, early in the night
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
"$bin" --data "$repo/data" --snapshot "$tmp/square.png" --size 1648x1648 --t 0.62 --time 40 --fov 34 --pitch -3 --no-grain >/dev/null
"$bin" --icon "$tmp/square.png" "$tmp/icon.png"
mkdir "$tmp/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$tmp/icon.png" --out "$tmp/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$tmp/icon.png" --out "$tmp/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$tmp/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Stahl View</string>
  <key>CFBundleDisplayName</key><string>Stahl View</string>
  <key>CFBundleIdentifier</key><string>nl.y-a-v-a.stahlview</string>
  <key>CFBundleExecutable</key><string>StahlView</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.entertainment</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 Vincent Bruijn. MIT License. Map data © Overture Maps Foundation, © OpenStreetMap contributors.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$app" >/dev/null 2>&1 || true
echo "$app"
