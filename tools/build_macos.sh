#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
bundle=bin/Witty.app
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
nim c -d:release -o:bin/witty src/witty.nim
cp bin/witty "$contents/MacOS/witty.new"
mv "$contents/MacOS/witty.new" "$contents/MacOS/witty"
cp LICENSE data/OFL-JuliaMono.txt "$contents/Resources/"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.treeform.witty</string>
  <key>CFBundleName</key><string>Witty</string>
  <key>CFBundleExecutable</key><string>witty</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
