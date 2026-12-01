#!/usr/bin/env bash
set -euo pipefail

# Builds ClarifySnapshots.app (snapshots.sh --build-only) and renders the 11 showcase clips and their PNG posters
# offscreen (`LSUIElement = true`, window at x = -20000) in English and Vietnamese. The renderer checks each clip as it
# writes it: every beat must find the stage it expects, and the file must read back as one H.264 track of 1600x900 at
# 30 FPS with the expected frame count, its movie header ahead of the media data (fast start), and a 1600x900 poster.
# Only when both languages finished and all 44 files exist does the script copy them into the output folder: the
# first argument, else OUTPUT_DIR, else ../web/public/videos, which must then belong to the web repository. It needs
# nothing beyond Xcode and macOS: no ffmpeg or ffprobe.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app}"
WORKSPACE_ROOT="$(cd "$ROOT/.." && pwd)"
OUT_BASE="${1:-${OUTPUT_DIR:-$WORKSPACE_ROOT/web/public/videos}}"
STAGE="$ROOT/build/snapshots/showcase-out"
SNAP_BIN="$ROOT/build/snapshots/bundles/ClarifySnapshots.app/Contents/MacOS/ClarifySnapshots"
SLUGS=(
    hero checkup junk-sweep security upkeep storage-map apps file-review cloud-files
    menu-bar-companion monitor-tools
)

if [[ -z "${1:-}" && -z "${OUTPUT_DIR:-}" && ! -f "$WORKSPACE_ROOT/web/package.json" ]]; then
    echo "showcase_videos.sh: $WORKSPACE_ROOT/web is not the web repository; pass an output folder or set OUTPUT_DIR" >&2
    exit 1
fi

"$ROOT/scripts/snapshots.sh" --build-only

rm -rf "$STAGE"
mkdir -p "$STAGE/en" "$STAGE/vi"

# Background jobs of a non-interactive shell ignore Ctrl-C, so the trap stops them when the script ends early.
EN_PID=""
VI_PID=""
stop_renderers() {
    kill ${EN_PID:+"$EN_PID"} ${VI_PID:+"$VI_PID"} 2>/dev/null || true
}
trap stop_renderers EXIT INT TERM

echo "Rendering the English and Vietnamese showcase clips offscreen..."
"$SNAP_BIN" --showcase-videos "$STAGE/en" -AppleLanguages "(en)" &
EN_PID=$!
"$SNAP_BIN" --showcase-videos "$STAGE/vi" -AppleLanguages "(vi)" &
VI_PID=$!

status=0
wait "$EN_PID" || status=$?
EN_PID=""
if ((status != 0)); then
    echo "showcase_videos.sh: the English render failed (exit $status); $OUT_BASE was not touched" >&2
    exit "$status"
fi
wait "$VI_PID" || status=$?
VI_PID=""
if ((status != 0)); then
    echo "showcase_videos.sh: the Vietnamese render failed (exit $status); $OUT_BASE was not touched" >&2
    exit "$status"
fi
trap - EXIT INT TERM

for locale in en vi; do
    for slug in "${SLUGS[@]}"; do
        for file in "$slug.mp4" "$slug-poster.png"; do
            if [[ ! -s "$STAGE/$locale/$file" ]]; then
                echo "showcase_videos.sh: $locale/$file is missing; $OUT_BASE was not touched" >&2
                exit 1
            fi
        done
    done
done

mkdir -p "$OUT_BASE/en" "$OUT_BASE/vi"
for locale in en vi; do
    for slug in "${SLUGS[@]}"; do
        cp "$STAGE/$locale/$slug.mp4" "$STAGE/$locale/$slug-poster.png" "$OUT_BASE/$locale/"
    done
done
rm -rf "$STAGE"

echo "Exported 22 checked showcase clips and 22 posters (1600x900, 30 FPS) to: $OUT_BASE"
