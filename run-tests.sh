#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

./build-app.sh

cache="$PWD/build/module-cache"
resources="$PWD/build/Foto-Metadaten.app/Contents/Resources/ExifTool"
fixtures="$(mktemp -d "$PWD/build/tests.XXXXXX")"
trap 'rm -rf "$fixtures"' EXIT

flags=(-swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$cache")
metadata=(Sources/PhotoFiles.swift Sources/Metadata.swift)
store=("${metadata[@]}" Sources/GallerySelection.swift Sources/FinalRound.swift
       Sources/PhotoStore.swift Sources/PhotoStore+Files.swift)

swiftc "${flags[@]}" "${metadata[@]}" Tests/main.swift -framework AppKit -o "$fixtures/metadata-test"
"$fixtures/metadata-test" "$resources" "$fixtures"

swiftc "${flags[@]}" "${store[@]}" Tests/ClipboardTest.swift -framework AppKit -framework SwiftUI -framework ImageIO \
    -o "$fixtures/clipboard-test"
"$fixtures/clipboard-test"

swiftc "${flags[@]}" "${store[@]}" Sources/PhotoImage.swift Tests/ReviewImageTest.swift \
    -framework AppKit -framework SwiftUI -framework ImageIO -o "$fixtures/review-image-test"
"$fixtures/review-image-test" "$resources" "$fixtures"

swiftc "${flags[@]}" "${metadata[@]}" Sources/GalleryCache.swift Sources/FinalRound.swift \
    Tests/FinalFilesTest.swift -o "$fixtures/final-files-test"
"$fixtures/final-files-test"
