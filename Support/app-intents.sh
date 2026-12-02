#!/bin/sh
# The App Intents metadata of Shortcuts and Spotlight, as Xcode's build makes
# it: the compiler writes down the conformances to the App Intents protocols
# (the toolchain's SwiftConstantValues/AppIntents.json, as a plain list), and
# appintentsmetadataprocessor turns them into Contents/Resources/Metadata.appintents.
# Both ship with Xcode only; with the command line tools alone this prints no
# flags and makes no metadata, and the app has no actions in Shortcuts.
#
#   app-intents.sh flags         the swift build flags, or nothing
#   app-intents.sh metadata APP  writes APP/Contents/Resources/Metadata.appintents
set -eu

toolchain=$(dirname "$(dirname "$(dirname "$(xcrun --find swift)")")")
protocols="$toolchain/usr/share/swift/SwiftConstantValues/AppIntents.json"
processor=$(xcrun --find appintentsmetadataprocessor 2>/dev/null || true)

case "${1:-}" in
flags)
    if [ -n "$processor" ] && [ -f "$protocols" ]; then
        # The compiler takes a plain JSON list of the protocols, as Xcode's
        # build writes it; the toolchain's file may wrap the list in
        # {"version": 1, "constValueProtocols": [...]}, which Xcode 26's
        # compiler calls malformed.
        mkdir -p .build
        list="$PWD/.build/app-intents-protocols.json"
        plutil -extract constValueProtocols json -o "$list" "$protocols" 2>/dev/null || cp "$protocols" "$list"
        echo "-Xswiftc -emit-const-values -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file -Xswiftc -Xfrontend -Xswiftc $list"
    fi
    ;;
metadata)
    app=$2
    if [ -z "$processor" ] || [ ! -f "$protocols" ]; then
        echo "No App Intents metadata: appintentsmetadataprocessor ships with Xcode." >&2
        exit 0
    fi
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    find "$PWD/Sources/DaftarUI" -name '*.swift' > "$work/sources"
    # The release build's values of DaftarUI, where the actions are: in
    # .build/arm64-apple-macosx/release/ with SwiftPM's native build (Xcode
    # 26, as on CI), in .build/out/…/Release/ with Swift Build (Xcode 27).
    # Only the newest build's folder, when both are there.
    newest=$(find "$PWD/.build" -ipath '*release*' -path '*DaftarUI*' -name '*.swiftconstvalues' -exec /bin/ls -t {} + 2>/dev/null | head -1)
    if [ -n "$newest" ]; then
        find "$(dirname "$newest")" -maxdepth 1 -name '*.swiftconstvalues' > "$work/values"
    else
        : > "$work/values"
    fi
    if [ ! -s "$work/values" ]; then
        echo "No .swiftconstvalues of DaftarUI: build with \`app-intents.sh flags\`." >&2
        exit 1
    fi
    "$processor" \
        --toolchain-dir "$toolchain" \
        --module-name DaftarUI \
        --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
        --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
        --platform-family macOS \
        --deployment-target 26.0 \
        --target-triple arm64-apple-macos26.0 \
        --bundle-identifier "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" \
        --binary-file "$app/Contents/MacOS/Daftar" \
        --source-file-list "$work/sources" \
        --swift-const-vals-list "$work/values" \
        --output "$app/Contents/Resources" \
        --deployment-aware-processing \
        --no-app-shortcuts-localization \
        --quiet-warnings
    test -f "$app/Contents/Resources/Metadata.appintents/extract.actionsdata"
    ;;
*)
    echo "usage: app-intents.sh flags | metadata APP" >&2
    exit 2
    ;;
esac
