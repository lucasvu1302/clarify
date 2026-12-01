#!/usr/bin/env bash
set -euo pipefail

# Builds ClarifySnapshots in an app bundle, then renders every screen, Settings tab, modal window and the menu
# bar panel to PNG files under build/snapshots/. Pass `--vi` to render in Vietnamese.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app}"
OUT="$ROOT/build/snapshots"
DERIVED_DATA="${DERIVED_DATA:-$ROOT/build/DerivedData}"
# The Makefile's destination, this Mac's own architecture, so `make build` and the snapshots share one build.
DESTINATION="${DESTINATION:-platform=macOS,arch=$(uname -m)}"
VI=0
BUILD_ONLY=0

for arg in "$@"; do
    case "$arg" in
        --vi) VI=1 ;;
        --build-only) BUILD_ONLY=1 ;;
        *)
            echo "usage: $0 [--vi | --build-only]" >&2
            exit 2
            ;;
    esac
done

bundle_info() {
    local bundle_id="$1"
    cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>ClarifySnapshots</string>
    <key>CFBundleIdentifier</key>
    <string>$bundle_id</string>
    <key>CFBundleName</key>
    <string>Clarify</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
EOF
}

build_snapshots() {
    local app="$OUT/bundles/ClarifySnapshots.app"
    local built_resources="$DERIVED_DATA/Build/Products/Debug/Clarify.app/Contents/Resources"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    swift build --package-path "$ROOT/ClarifyKit" --product ClarifySnapshots >/dev/null
    local bin
    bin="$(swift build --package-path "$ROOT/ClarifyKit" --show-bin-path)/ClarifySnapshots"
    cp "$bin" "$app/Contents/MacOS/ClarifySnapshots"
    # SoundPlayer, Localizable.xcstrings and the app icon live in the built Clarify.app bundle. It is built every time,
    # incrementally, so a catalog changed since the last build is drawn as it is now; -quiet shows only its warnings
    # and errors, filtered like every make build (run_redacted.sh keeps xcodebuild's own status).
    "$ROOT/scripts/run_redacted.sh" xcodebuild -project "$ROOT/Clarify.xcodeproj" -scheme Clarify -configuration Debug \
        -derivedDataPath "$DERIVED_DATA" -destination "$DESTINATION" -quiet build
    cp -R "$built_resources/." "$app/Contents/Resources/"
    bundle_info "com.lucasvu-labs.clarify.snapshots.app" > "$app/Contents/Info.plist"
    codesign --force --sign - "$app" >/dev/null 2>&1
}

build_snapshots

if [[ "$BUILD_ONLY" -eq 1 ]]; then
    echo "Built ClarifySnapshots bundle: $OUT/bundles/ClarifySnapshots.app"
    exit 0
fi

if [[ "$VI" -eq 1 ]]; then
    rm -rf "$OUT/vi"
    mkdir -p "$OUT/vi"
    "$OUT/bundles/ClarifySnapshots.app/Contents/MacOS/ClarifySnapshots" "$OUT/vi" -AppleLanguages "(vi)"
    echo "Vietnamese snapshots: $OUT/vi"
else
    rm -rf "$OUT/en"
    mkdir -p "$OUT/en"
    "$OUT/bundles/ClarifySnapshots.app/Contents/MacOS/ClarifySnapshots" "$OUT/en" -AppleLanguages "(en)"
    echo "Snapshots: $OUT/en"
fi
