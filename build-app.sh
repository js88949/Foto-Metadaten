#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/build/Foto-Metadaten.app"
exifroot="${EXIFTOOL_ROOT:-/opt/homebrew/opt/exiftool}"
if [[ -d "$app" ]]; then
    chmod -R u+w "$app"
    rm -rf "$app"
fi
mkdir -p build/module-cache "$app/Contents/MacOS" "$app/Contents/Resources/ExifTool/lib"
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$PWD/build/module-cache" -O Sources/*.swift -o "$app/Contents/MacOS/FotoMetadaten" -framework SwiftUI -framework AppKit -framework MapKit -framework ImageIO
cp "$exifroot/libexec/bin/exiftool" "$app/Contents/Resources/ExifTool/exiftool"
cp -R "$exifroot/libexec/lib/perl5/Image" "$exifroot/libexec/lib/perl5/File" "$app/Contents/Resources/ExifTool/lib/"
cp "$exifroot/README" "$app/Contents/Resources/ExifTool/README"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Foto-Metadaten</string>
    <key>CFBundleDisplayName</key><string>Foto-Metadaten</string>
    <key>CFBundleExecutable</key><string>FotoMetadaten</string>
    <key>CFBundleIdentifier</key><string>de.jonasschon.fotometadaten</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.3.0</string>
    <key>CFBundleVersion</key><string>7</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>CFBundleDevelopmentRegion</key><string>de</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon</string>
</dict>
</plist>
PLIST
swiftc -module-cache-path "$PWD/build/module-cache" Tools/IconGenerator.swift -o build/icon-generator -framework AppKit
mkdir -p build/AppIcon.iconset
build/icon-generator build/AppIcon.iconset
python3 Tools/make-icns.py build/AppIcon.iconset "$app/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
