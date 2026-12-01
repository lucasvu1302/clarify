#!/usr/bin/env bash
# Builds the files of a Clarify GitHub release from a source tree (ADR-CLARIFY-2026-11-30-005). It builds the universal
# Release app with ad hoc signing whatever Config/Local.xcconfig names, re-signs a copy with scripts/dmg_adhoc_sign.sh
# as make dmg does, and checks it with scripts/check-dist-app.sh. Then it packs the copy as
# Clarify_X.Y.Z_universal.dmg, the app beside a link to /Applications, and as Clarify_X.Y.Z_universal.zip; it mounts the
# disk image and unpacks the zip to check the app inside each, and last writes SHA256SUMS.txt. The files reach --out
# only once the build and every check passed. The Release workflow runs it on a tag; make dist runs it on this checkout.
#   scripts/package-release.sh --source <dir> --out <dir> [--version X.Y.Z]
# --out must be missing or empty. --version, which the workflow takes from the tag, stops the run before the build when
# the app target names another version; without it the target's version names the files. The scripts come from this
# script's own folder, so a workflow run builds an older tag with today's checks. xcodebuild's output goes through
# scripts/run_redacted.sh into a log in the work folder, so no log keeps a signing identity. Xcode registers the app it
# builds with Launch Services, so the script unregisters every copy it made as it removes its work folder. It exits 1
# when the build or a check fails and 2 on a wrong argument.
set -euo pipefail

here="$(cd -P "$(dirname "$0")" && pwd)"
HELPER=com.lucasvu-labs.clarify.helper
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# xcode-select may point at the Command Line Tools, which have no xcodebuild: use Xcode, as the Makefile does.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

usage() {
  echo "usage: scripts/package-release.sh --source <dir> --out <dir> [--version X.Y.Z]" >&2
  exit 2
}

source_dir="" out="" version=""
while (($#)); do
  (($# >= 2)) || usage
  case "$1" in
    --source) source_dir="$2" ;;
    --out) out="$2" ;;
    --version) version="$2" ;;
    *) usage ;;
  esac
  shift 2
done
[[ -n "$source_dir" && -d "$source_dir/Clarify.xcodeproj" && -n "$out" ]] || usage
for tool in xcodebuild hdiutil ditto shasum codesign lipo python3 /usr/libexec/PlistBuddy; do
  command -v "$tool" >/dev/null || {
    echo "package-release: $tool is missing" >&2
    exit 2
  }
done
[[ -z "$version" || "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage
if [[ -e "$out" && -n "$(ls -A "$out")" ]]; then
  echo "package-release: $out is not empty" >&2
  exit 2
fi
# A folder this run makes is taken away again, empty, when the run fails.
made_out=no
[[ -e "$out" ]] || made_out=yes
mkdir -p "$out"
source_dir="$(cd -P "$source_dir" && pwd)"
out="$(cd -P "$out" && pwd)"

work="$(mktemp -d "${TMPDIR:-/tmp}/clarify-dist.XXXXXX")"
work="$(cd -P "$work" && pwd)"
cleanup() {
  local app
  if [[ -d "$work/mount" ]]; then hdiutil detach -force "$work/mount" >/dev/null 2>&1 || true; fi
  if [[ -x "$LSREGISTER" ]]; then
    while IFS= read -r -d '' app; do
      "$LSREGISTER" -u "$app" >/dev/null 2>&1 || true
    done < <(find "$work" -name Clarify.app -type d -prune -print0 2>/dev/null)
  fi
  rm -rf "$work"
  if [[ "$made_out" == yes ]]; then rmdir "$out" 2>/dev/null || true; fi
}
trap cleanup EXIT
# bash 3.2 may end on SIGTERM, SIGHUP or SIGINT without running the EXIT trap: exit through it instead.
trap 'exit 130' INT
trap 'exit 143' TERM HUP

project=(-project "$source_dir/Clarify.xcodeproj")
xcode="$(xcodebuild -version)"
echo "package-release: ${xcode%%$'\n'*}, building $source_dir"

# The version the app target names, read before the build: a tag whose target names another version stops here. The
# settings, which name the team Config/Local.xcconfig gives, stay in a variable; xcodebuild's errors are shown only
# through the same filter as every other xcodebuild output.
if ! settings="$(xcodebuild "${project[@]}" -target Clarify -configuration Release -showBuildSettings 2>"$work/settings.err")"; then
  "$here/redact_build_log.sh" <"$work/settings.err" >&2
  echo "package-release: xcodebuild could not read the app target's build settings" >&2
  exit 1
fi
named="$(printf '%s\n' "$settings" | awk '$1 == "MARKETING_VERSION" && !seen { print $3; seen = 1 }')"
if [[ ! "$named" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "package-release: the app target names no X.Y.Z MARKETING_VERSION" >&2
  exit 1
fi
if [[ -n "$version" && "$named" != "$version" ]]; then
  echo "package-release: the app target names version $named, not $version" >&2
  exit 1
fi
version="$named"

# The Release configuration builds arm64 and x86_64 for a generic Mac, as make release does. The settings given here
# sign ad hoc and leave the team out even where Config/Local.xcconfig names one.
echo "package-release: building the universal Release app"
log="$work/build.log"
if ! "$here/run_redacted.sh" xcodebuild "${project[@]}" -scheme Clarify -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$work/DerivedData" CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  build >"$log" 2>&1; then
  grep -E 'error:|\*\* BUILD FAILED' "$log" >&2 || tail -n 40 "$log" >&2
  echo "package-release: the Release build failed" >&2
  exit 1
fi
built="$work/DerivedData/Build/Products/Release/Clarify.app"
if [[ ! -d "$built" ]]; then
  echo "package-release: the build holds no Clarify.app" >&2
  exit 1
fi

stage="$work/stage"
mkdir "$stage"
ditto "$built" "$stage/Clarify.app"
if ! "$here/dmg_adhoc_sign.sh" "$stage/Clarify.app" "$HELPER" >"$work/sign.log" 2>&1; then
  cat "$work/sign.log" >&2
  echo "package-release: the ad hoc signature failed" >&2
  exit 1
fi
"$here/check-dist-app.sh" "$stage/Clarify.app" "$version" || exit 1
ln -s /Applications "$stage/Applications"

packed="$work/packed"
mkdir "$packed"
dmg="$packed/Clarify_${version}_universal.dmg"
echo "package-release: packing the disk image"
# GitHub's macOS runners sometimes answer hdiutil create with "Resource busy": three tries.
for attempt in 1 2 3; do
  if hdiutil create -volname "Clarify $version" -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 \
    -ov "$dmg" >"$work/hdiutil.log" 2>&1; then
    break
  fi
  if ((attempt == 3)); then
    cat "$work/hdiutil.log" >&2
    echo "package-release: hdiutil could not make the disk image" >&2
    exit 1
  fi
  sleep 5
done
if ! hdiutil verify "$dmg" >/dev/null 2>&1; then
  echo "package-release: the disk image does not verify" >&2
  exit 1
fi

mount="$work/mount"
mkdir "$mount"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$dmg" >/dev/null
entries="$(cd "$mount" && ls | sort | tr '\n' ' ')"
link="$(readlink "$mount/Applications" || true)"
inside=yes
"$here/check-dist-app.sh" "$mount/Clarify.app" "$version" >/dev/null || inside=no
if [[ -x "$LSREGISTER" ]]; then "$LSREGISTER" -u "$mount/Clarify.app" >/dev/null 2>&1 || true; fi
hdiutil detach "$mount" >/dev/null 2>&1 || hdiutil detach -force "$mount" >/dev/null
rmdir "$mount"
if [[ "$entries" != "Applications Clarify.app " || "$link" != /Applications || "$inside" != yes ]]; then
  echo "package-release: the disk image holds ${entries:-nothing}, its Applications link points to" \
    "${link:-nothing}, and its app passes the check: $inside" >&2
  exit 1
fi

echo "package-release: packing the zip"
zip="$packed/Clarify_${version}_universal.zip"
ditto -c -k --keepParent "$stage/Clarify.app" "$zip"
unpacked="$work/unzip"
mkdir "$unpacked"
ditto -x -k "$zip" "$unpacked"
if [[ "$(cd "$unpacked" && ls -A)" != Clarify.app ]] ||
  ! "$here/check-dist-app.sh" "$unpacked/Clarify.app" "$version" >/dev/null; then
  echo "package-release: the zip holds more than a Clarify.app that passes the check" >&2
  exit 1
fi

mv "$packed"/* "$out"/
(cd "$out" && shasum -a 256 "Clarify_${version}_universal.dmg" "Clarify_${version}_universal.zip" >SHA256SUMS.txt &&
  shasum -a 256 -c SHA256SUMS.txt >/dev/null)
echo "package-release: Clarify $version in $out:"
for file in "$out"/*; do
  printf '  %6s  %s\n' "$(du -h "$file" | cut -f 1)" "${file##*/}"
done
