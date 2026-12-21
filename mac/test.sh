#!/bin/bash
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -target "$(uname -m)-apple-macos26.0" -D MARGIN_TESTS *.swift tests/*.swift -o "$tmp/checks"
sed 's|/usr/bin/iconutil|/usr/bin/false|' icon/make-icon.swift > "$tmp/make-icon.swift"
swiftc "$tmp/make-icon.swift" -o "$tmp/icon"
"$tmp/checks" "$tmp"
