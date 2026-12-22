#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

./build-app.sh

cache="$PWD/build/module-cache"
resources="$PWD/build/Foto-Metadaten.app/Contents/Resources/ExifTool"
fixtures="$(mktemp -d "$PWD/build/tests.XXXXXX")"
trap 'rm -rf "$fixtures"' EXIT

swiftc -swift-version 5 -target arm64-apple-macosx14.0 \
    -module-cache-path "$cache" \
    Sources/Metadata.swift Tests/main.swift \
    -framework AppKit -o build/metadata-test
./build/metadata-test "$resources" "$fixtures"

swiftc -swift-version 5 -target arm64-apple-macosx14.0 \
    -module-cache-path "$cache" \
    Sources/Metadata.swift Sources/GallerySelection.swift Sources/PhotoStore.swift \
    Tests/ClipboardTest.swift -framework AppKit -framework SwiftUI -framework ImageIO \
    -o build/clipboard-test
./build/clipboard-test

swiftc -swift-version 5 -target arm64-apple-macosx14.0 \
    -module-cache-path "$cache" \
    Sources/Metadata.swift Sources/GallerySelection.swift Sources/PhotoStore.swift Sources/PhotoImage.swift \
    Tests/ReviewImageTest.swift -framework AppKit -framework SwiftUI -framework ImageIO \
    -o build/review-image-test
./build/review-image-test "$resources" "$fixtures"
