#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
version="${1:-0.1.0}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Versione attesa: major.minor.patch" >&2
    exit 1
fi

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$stage/ModuleCache}"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
app="$stage/MONOC-04.app"
output="$root/dist"
mkdir -p "$app/Contents/MacOS" "$output"
for arch in arm64 x86_64; do
    xcrun swiftc -O -swift-version 5 -target "$arch-apple-macosx14.0" \
        "$root"/macOS/Sources/MONOC04/*.swift -o "$stage/MONOC04-$arch"
done
xcrun lipo -create "$stage/MONOC04-arm64" "$stage/MONOC04-x86_64" -output "$app/Contents/MacOS/MONOC04"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MONOC04</string>
<key>CFBundleIdentifier</key><string>com.mavrizio.monoc04</string>
<key>CFBundleName</key><string>MONOC-04</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

identity="${MONOC_CODESIGN_IDENTITY:--}"
if [[ "$identity" == "-" ]]; then
    codesign --force --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict "$app"
mkdir "$stage/image"
mv "$app" "$stage/image/"
ln -s /Applications "$stage/image/Applications"
hdiutil create -quiet -ov -format UDZO -volname MONOC-04 -srcfolder "$stage/image" "$output/MONOC-04-macOS.dmg"
if [[ "$identity" != "-" ]]; then
    codesign --force --timestamp --sign "$identity" "$output/MONOC-04-macOS.dmg"
fi
if [[ -n "${MONOC_NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$output/MONOC-04-macOS.dmg" --keychain-profile "$MONOC_NOTARY_PROFILE" --wait
    xcrun stapler staple "$output/MONOC-04-macOS.dmg"
fi
