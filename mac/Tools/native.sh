#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build="$HOME/Library/Developer/Xcode/DerivedData/Paigram/Build"
products="$build/Products/Release"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
contents="$work/Check.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
app="$products/Telegram.app/Contents"
# The harness compiles its own fixtures. Verify the app target also exposes
# the stored properties Combine needs to connect @Published to objectWillChange.
if ! xcrun nm "$app/MacOS/Telegram.debug.dylib" | grep PGService | xcrun swift-demangle | grep -F 'reflection metadata field descriptor Telegram.PGService' >/dev/null; then
    echo "Missing PGService reflection metadata in the Mac app. Rebuild with Swift reflection enabled." >&2
    exit 1
fi
cp "$app"/Resources/{Assets.car,anim_unpin.json,anim_delete.json,anim_archive.json} "$contents/Resources/"
plutil -create xml1 "$contents/Info.plist"
plutil -insert CFBundleExecutable -string check "$contents/Info.plist"
plutil -insert CFBundleIdentifier -string com.elumixor.paigram.test.controls "$contents/Info.plist"
plutil -insert LSBackgroundOnly -bool YES "$contents/Info.plist"
checkout="${PAIGRAM_MAC_CHECKOUT:-../../../paigram-mac}"
# The standalone compiler does not see the app's Objective-C bridging header.
{ printf 'import AppKit\nimport SwiftSignalKit\n'; cat "$checkout/Telegram-Mac/LAnimationButton.swift"; } > "$work/LAnimationButton.swift"
maps=()
for file in "$build"/Intermediates.noindex/GeneratedModuleMaps/*.modulemap; do
    maps+=(-Xcc "-fmodule-map-file=$file")
    header=$(awk -F'"' '/umbrella / {print $2; exit}' "$file")
    if [[ -d "$header" ]]; then
        maps+=(-Xcc "-I$header")
    elif [[ -n "$header" ]]; then
        parent=${header%/*}
        maps+=(-Xcc "-I${parent%/*}")
    fi
done
swiftc -D PAIGRAM_DEV -parse-as-library -target arm64-apple-macos13 -I "$products" -F "$products" \
    "${maps[@]}" -framework RLottie "$app/MacOS/Telegram.debug.dylib" \
    -Xlinker -rpath -Xlinker "$app/MacOS" -Xlinker -rpath -Xlinker "$app/Frameworks" \
    "$work/LAnimationButton.swift" ../PaigramService.swift ../PaigramViews.swift Native.swift -o "$contents/MacOS/check"
"$contents/MacOS/check" "$@"
