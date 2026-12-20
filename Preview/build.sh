#!/bin/bash
set -eu
cd "$(dirname "$0")"/..
app="打开神经预览.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Star.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.xingya.astra.preview</string>
<key>CFBundleExecutable</key><string>ShowNerves</string>
<key>CFBundleName</key><string>打开神经预览</string>
<key>CFBundleIconFile</key><string>Star</string>
<key>CFBundleShortVersionString</key><string>3.1</string>
<key>CFBundleVersion</key><string>310</string>
<key>LSUIElement</key><true/>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
swiftc -O Preview/main.swift -o "$app/Contents/MacOS/ShowNerves"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
