#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
bundle=bin/Witty.app
contents="$bundle/Contents"
iconset=bin/Witty.iconset
mkdir -p "$contents/MacOS" "$contents/Resources" "$iconset"
nim c -d:release -o:bin/witty src/witty.nim
cp bin/witty "$contents/MacOS/Witty.new"
# Replacing the old executable can preserve its lowercase name on macOS.
if [ -f "$contents/MacOS/witty" ]; then
  mv "$contents/MacOS/witty" "$contents/MacOS/Witty"
fi
mv "$contents/MacOS/Witty.new" "$contents/MacOS/Witty"
cp LICENSE data/OFL-JuliaMono.txt data/OFL-Rubik.txt "$contents/Resources/"
for size in 16 32 128 256 512; do
  icon="$iconset/icon_${size}x${size}"
  retina=$((size * 2))
  sips -z "$size" "$size" data/app-icon.png --out "$icon.png" >/dev/null
  sips -z "$retina" "$retina" data/app-icon.png --out "$icon@2x.png" >/dev/null
done
iconutil -c icns -o "$contents/Resources/Witty.icns" "$iconset"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.treeform.witty</string>
  <key>CFBundleName</key><string>Witty</string>
  <key>CFBundleDisplayName</key><string>Witty</string>
  <key>CFBundleExecutable</key><string>Witty</string>
  <key>CFBundleIconFile</key><string>Witty.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
