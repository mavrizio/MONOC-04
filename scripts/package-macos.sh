#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
version="${1:-$(sed -nE 's/^constexpr char VERSION\[\] = "([0-9.]+)";/\1/p' "$root/firmware/src/main.cpp")}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Versione attesa: major.minor.patch" >&2
    exit 1
fi

output="$root/dist"
mkdir -p "$output"
stage="$(mktemp -d "$output/.package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$stage/ModuleCache}"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
app="$stage/MONOC-04.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconset="$stage/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$root/macOS/Resources/AppIcon.png" \
        --out "$iconset/icon_${size}x${size}.png" >/dev/null
    doubled=$((size * 2))
    sips -z "$doubled" "$doubled" "$root/macOS/Resources/AppIcon.png" \
        --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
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
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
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

local_app="$output/MONOC-04.app"
previous_app="$stage/previous.app"
if [[ -e "$local_app" || -L "$local_app" ]]; then
    mv "$local_app" "$previous_app"
fi
if ! mv "$stage/image/MONOC-04.app" "$local_app"; then
    if [[ -e "$previous_app" || -L "$previous_app" ]]; then
        mv "$previous_app" "$local_app"
    fi
    exit 1
fi
printf 'App locale: %s\n' "$local_app"
