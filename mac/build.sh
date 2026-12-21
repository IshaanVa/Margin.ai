#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="$PWD/build/Margin Anywhere.app"
# Do not silently replace a development-signed build with another identity.
previous=$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^Authority=\(Apple Development: .*\)/\1/p')
identity=$(security find-identity -v -p codesigning | awk -F'"' -v previous="$previous" '
    $2 ~ /^Apple Development: / && (!previous || $2 == previous) {split($1,parts," "); print parts[2]; exit}')
if [[ -n "$previous" && -z "$identity" ]]; then
    echo "The previous Apple Development identity is unavailable. Leaving the installed build intact." >&2
    exit 1
fi
mkdir -p "$app/Contents/"{MacOS,Resources}
swiftc -target "$(uname -m)-apple-macos26.0" main.swift Context.swift Pin.swift Commands.swift Sharing.swift Dreaming.swift -o "$app/Contents/MacOS/Margin"
cp index.html "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.margin.anywhere</string>
<key>CFBundleName</key><string>Margin Anywhere</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleExecutable</key><string>Margin</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSServices</key><array><dict>
<key>NSMenuItem</key><dict><key>default</key><string>Ask Margin</string></dict>
<key>NSMessage</key><string>askMargin</string>
<key>NSPortName</key><string>Margin Anywhere</string>
<key>NSRequiredContext</key><dict/>
<key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
</dict></array>
</dict></plist>
PLIST
codesign --force --sign "${identity:--}" "$app"
# Refresh the bundle timestamp so Launch Services notices changed Services metadata.
touch "$app"
