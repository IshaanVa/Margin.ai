#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="$PWD/build/Margin Anywhere.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
swiftc -target "$(uname -m)-apple-macos26.0" main.swift Context.swift Pin.swift Commands.swift Sharing.swift -o "$app/Contents/MacOS/Margin"
cp index.html "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.margin.anywhere</string>
<key>CFBundleName</key><string>Margin Anywhere</string>
<key>CFBundleExecutable</key><string>Margin</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSServices</key><array><dict>
<key>NSMenuItem</key><dict><key>default</key><string>Ask Margin</string></dict>
<key>NSMessage</key><string>askMargin</string>
<key>NSPortName</key><string>Margin Anywhere</string>
<key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
</dict></array>
</dict></plist>
PLIST
identity=$(security find-identity -v -p codesigning | awk '/"Apple Development: / && !found {print $2;found=1}')
codesign --force --sign "${identity:--}" "$app"
