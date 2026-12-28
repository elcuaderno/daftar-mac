VERSION := `cat VERSION`
APP := "build/Daftar.app"
QL := "build/Daftar.app/Contents/PlugIns/DaftarQuickLook.appex"

default:
    @just --list

# the reading view's JavaScript, from web/src into Sources/Daftar/Reader
web:
    cd web && npm ci --silent && npm run build --silent

# a debug build
build: web
    swift build

# every test: the core in Swift, the renderer in node
test: web
    swift test
    cd web && npm test

# the paths a person waits on, timed on a made-up vault of 20,000 notes, in a release build
bench: web
    DAFTAR_BENCH=1 swift test -c release --filter BenchmarkTests

# the plain editor's main-thread time per key and per frame, on a long note in a window, in a release build
bench-editor: web
    DAFTAR_BENCH=1 swift test -c release --filter EditorBenchmarkTests

# build/Daftar.app, signed ad hoc
app: web
    swift build -c release --arch arm64 $(Support/app-intents.sh flags)
    rm -rf {{ APP }}
    mkdir -p {{ APP }}/Contents/MacOS {{ APP }}/Contents/Resources
    cp "$(swift build -c release --arch arm64 --show-bin-path)/Daftar" {{ APP }}/Contents/MacOS/
    cp -R "$(swift build -c release --arch arm64 --show-bin-path)/Daftar_DaftarUI.bundle" {{ APP }}/Contents/Resources/
    # SwiftPM can keep an old copy of the reader: the one `just web` made is the one the app gets.
    # The bundle is `Contents/Resources/Reader` with the command line tools and flat with Xcode's SwiftPM.
    reader="$(find {{ APP }}/Contents/Resources/Daftar_DaftarUI.bundle -type d -name Reader | head -1)"; test -n "$reader" && cp -R Sources/DaftarUI/Reader/. "$reader/" && cmp -s Sources/DaftarUI/Reader/reader.js "$reader/reader.js"
    sed 's/VERSION/{{ VERSION }}/g' Support/Info.plist > {{ APP }}/Contents/Info.plist
    if [ -f Support/Daftar.icns ]; then cp Support/Daftar.icns {{ APP }}/Contents/Resources/; fi
    # Shortcuts' and Spotlight's actions (Intents.swift); with Xcode only.
    Support/app-intents.sh metadata {{ APP }}
    # The Quick Look extension: its executable, its Info.plist, the renderer, and the reader's styles and fonts.
    mkdir -p {{ QL }}/Contents/MacOS {{ QL }}/Contents/Resources
    cp "$(swift build -c release --arch arm64 --show-bin-path)/DaftarQuickLook" {{ QL }}/Contents/MacOS/
    sed 's/VERSION/{{ VERSION }}/g' Support/QuickLook/Info.plist > {{ QL }}/Contents/Info.plist
    cp web/dist/quicklook.js Sources/DaftarUI/Reader/reader.css Sources/DaftarUI/Reader/tasks.css Sources/DaftarUI/Reader/callouts.css {{ QL }}/Contents/Resources/
    # Its fonts, each with its licence; Literata's italic is the app's alone.
    for font in literata vazirmatn; do mkdir -p {{ QL }}/Contents/Resources/fonts/$font && cp Sources/DaftarUI/Reader/fonts/$font/OFL.txt {{ QL }}/Contents/Resources/fonts/$font/; done
    cp Sources/DaftarUI/Reader/fonts/literata/Literata.ttf {{ QL }}/Contents/Resources/fonts/literata/
    cp Sources/DaftarUI/Reader/fonts/vazirmatn/Vazirmatn.ttf {{ QL }}/Contents/Resources/fonts/vazirmatn/
    # Inside out, and without --deep: --deep signs the extension again without its sandbox, and Quick Look refuses it.
    codesign --force --sign - --entitlements Support/QuickLook/QuickLook.entitlements {{ QL }}
    codesign --force --sign - {{ APP }}
    @echo "{{ APP }} {{ VERSION }}"

# build the app and start it
run: app
    open {{ APP }}

# copy the app to /Applications
install: app
    rm -rf /Applications/Daftar.app
    cp -R {{ APP }} /Applications/

# Support/Daftar.icns from art/icon.png, the logo of Daftar on Android too, and the menu bar image from art/mark.svg
icon:
    python3 Support/make-icon.py art/icon.png Support/Daftar.icns art/mark.svg Sources/DaftarUI/Images

# features.json, what this app has of the shared specs, held to the code, the tags and VERSION by the sibling daftar-linux checkout's script
features-check:
    node "${DAFTAR_LINUX:-../daftar-linux}/tools/features.mjs" check .

# set the release version: VERSION, and what features.json has waiting for a release (e.g. `just bump 0.40.0`)
bump version:
    node "${DAFTAR_LINUX:-../daftar-linux}/tools/features.mjs" stamp . {{ version }}
    echo {{ version }} > VERSION
    @echo "next: commit it as its own commit, then git tag -a v{{ version }} -m 'v{{ version }}' && git push --follow-tags"

# the release of the tag at HEAD, built and published from this Mac, for when GitHub has no macOS runner: CI's checks, but no attestation, and this Mac's Xcode, which can be newer than CI's
[confirm("This publishes the release from this Mac. Go on? (y/N)")]
release-here:
    #!/usr/bin/env bash
    set -euo pipefail
    repo=elcuaderno/daftar-mac
    tag="v{{ VERSION }}"
    zip="Daftar-{{ VERSION }}.zip"
    stop() { echo "error: $1" >&2; exit 1; }
    public() { [ "$(gh release view "$tag" -R "$repo" --json isDraft -q .isDraft 2>/dev/null)" = false ]; }
    [ -z "$(git status --porcelain)" ] || stop "the checkout has changes"
    [ "$(gh api "repos/$repo/commits/$tag" --jq .sha)" = "$(git rev-parse HEAD)" ] || stop "HEAD is not $tag on GitHub"
    ! public || stop "$tag is public already"
    just test
    just app
    test -s {{ APP }}/Contents/Resources/Metadata.appintents/extract.actionsdata || stop "the app has no App Intents metadata"
    codesign --verify --strict {{ APP }}
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    ditto -c -k --keepParent {{ APP }} "$work/$zip"
    cd "$work"
    shasum -a 256 "$zip" > "$zip.sha256"
    # CI may have found a runner meanwhile.
    ! public || stop "$tag is public already"
    gh release view "$tag" -R "$repo" >/dev/null 2>&1 || gh release create "$tag" -R "$repo" --draft --verify-tag --title "$tag" --generate-notes
    gh release upload "$tag" "$zip" "$zip.sha256" -R "$repo" --clobber
    want=$(cut -d' ' -f1 "$zip.sha256")
    [ "$(gh release view "$tag" -R "$repo" --json assets -q ".assets[] | select(.name == \"$zip\") | .digest")" = "sha256:$want" ] || stop "the zip on the release is not the one built here; it is still a draft"
    gh release edit "$tag" -R "$repo" --draft=false --latest
    # The tap's own bump moves the cask.
    gh workflow run bump.yaml -R elcuaderno/homebrew-tap

# the command table, copied from the sibling daftar-linux checkout's docs/specs/commands.json
commands:
    test -f "${DAFTAR_LINUX:-../daftar-linux}"/docs/specs/commands.json
    cp "${DAFTAR_LINUX:-../daftar-linux}"/docs/specs/commands.json Sources/DaftarUI/Resources/commands.json

# the themes, copied from the sibling daftar-linux checkout's docs/specs/palettes.json into the app and the reader's CSS
palettes:
    test -f "${DAFTAR_LINUX:-../daftar-linux}"/docs/specs/palettes.json
    cp "${DAFTAR_LINUX:-../daftar-linux}"/docs/specs/palettes.json Sources/DaftarUI/Resources/palettes.json
    node web/palettes.mjs Sources/DaftarUI/Resources/palettes.json

# the shared test cases, copied from the sibling daftar-linux checkout's docs/specs/cases
cases:
    test -f "${DAFTAR_LINUX:-../daftar-linux}"/docs/specs/cases/task-read.json
    rm -f Tests/Cases/*.json
    cp "${DAFTAR_LINUX:-../daftar-linux}"/docs/specs/cases/*.json Tests/Cases/
