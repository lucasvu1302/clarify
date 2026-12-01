#!/usr/bin/env bash
# Checks one Clarify.app before it goes into a GitHub release, as scripts/package-release.sh runs it on the build
# (ADR-CLARIFY-2026-11-30-005, ADR-CLARIFY-2026-11-30-001):
#   - the app passes codesign --verify --deep --strict, and the app and its embedded helper are signed ad hoc, with no
#     team, and carry the Hardened Runtime;
#   - the app's entitlements are among the four it has: the App Sandbox key set to false, Apple Events, user-selected
#     files and network client; the helper has none. So neither has get-task-allow, which the helper refuses in a
#     caller;
#   - the app and the helper hold both arm64 and x86_64;
#   - the app holds the helper's LaunchDaemon plist, naming the helper, and no Debug build's Clarify.debug.dylib;
#   - the app carries the version asked for, Clarify's bundle ID and LSMinimumSystemVersion 26.0.
# It names each thing it finds wrong, never an identity's name or a team ID, and exits 1; it exits 2 on a wrong argument
# and 0 otherwise, with one line that sums the build up.
#   scripts/check-dist-app.sh <Clarify.app> <X.Y.Z>
set -euo pipefail

HELPER=com.lucasvu-labs.clarify.helper

usage() {
  echo "usage: scripts/check-dist-app.sh <Clarify.app> <X.Y.Z>" >&2
  exit 2
}
(($# == 2)) || usage
for tool in codesign lipo python3 /usr/libexec/PlistBuddy; do
  command -v "$tool" >/dev/null || {
    echo "check-dist-app: $tool is missing" >&2
    exit 2
  }
done
app="$1" version="$2"
[[ -d "$app/Contents/MacOS" && "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage
helper="$app/Contents/MacOS/$HELPER"
daemon="$app/Contents/Library/LaunchDaemons/$HELPER.plist"
want="arm64 x86_64"

problems=0
problem() {
  echo "check-dist-app: $*" >&2
  problems=$((problems + 1))
}
# has_line <text> <extended regex>: whether a line of the text matches. grep -c reads all of its input, so printf never
# writes into a closed pipe, which pipefail would count as a failure.
has_line() { printf '%s\n' "$1" | grep -cE -- "$2" >/dev/null; }
# words_in_order <words>: the words sorted, on one line.
words_in_order() { printf '%s\n' $1 | sort | tr '\n' ' ' | sed 's/ $//'; }
# entitlements <path>: one line per entitlement, its name, and =true or =false for a boolean; never another value,
# which could hold a team ID.
entitlements() {
  codesign --display --entitlements - --xml "$1" 2>/dev/null | python3 -I -c '
import plistlib, sys
data = sys.stdin.buffer.read()
start = data.find(b"<?xml")
start = start if start >= 0 else data.find(b"<plist")
for key, value in sorted((plistlib.loads(data[start:]) if start >= 0 else {}).items()):
    print(key + ("=true" if value is True else "=false" if value is False else ""))
'
}

[[ -f "$helper" ]] || problem "the app holds no Contents/MacOS/$HELPER"
if [[ -f "$daemon" ]]; then
  label="$(/usr/libexec/PlistBuddy -c 'Print :Label' "$daemon" 2>/dev/null || true)"
  program="$(/usr/libexec/PlistBuddy -c 'Print :BundleProgram' "$daemon" 2>/dev/null || true)"
  [[ "$label" == "$HELPER" && "$program" == "Contents/MacOS/$HELPER" ]] ||
    problem "the LaunchDaemon plist names ${label:-no label} and ${program:-no program}, not the helper"
else
  problem "the app holds no LaunchDaemon plist Contents/Library/LaunchDaemons/$HELPER.plist"
fi
[[ ! -e "$app/Contents/MacOS/Clarify.debug.dylib" ]] || problem "the app holds Clarify.debug.dylib, which only Debug builds have"
codesign --verify --deep --strict "$app" 2>/dev/null || problem "codesign --verify --deep --strict fails"

for part in "app=$app" "helper=$helper"; do
  label="${part%%=*}" path="${part#*=}"
  [[ -e "$path" ]] || continue
  if ! info="$(codesign --display --verbose=2 "$path" 2>&1)"; then
    problem "$label is not signed"
    continue
  fi
  has_line "$info" '^Signature=adhoc$' || problem "$label is not signed ad hoc"
  if has_line "$info" '^TeamIdentifier=' && ! has_line "$info" '^TeamIdentifier=not set$'; then
    problem "$label is signed with a team"
  fi
  has_line "$info" '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' || problem "$label lacks the Hardened Runtime"

  granted="$(entitlements "$path")" || { problem "$label's entitlements cannot be read"; granted=""; }
  for entry in $granted; do
    case "$label=$entry" in
      app=com.apple.security.app-sandbox=false | app=com.apple.security.automation.apple-events=true | \
        app=com.apple.security.files.user-selected.read-write=true | app=com.apple.security.network.client=true) ;;
      app=com.apple.security.app-sandbox=*) problem "the app turns the App Sandbox on" ;;
      *) problem "$label has the entitlement ${entry%%=*}" ;;
    esac
  done
  if [[ "$label" == app && " ${granted//$'\n'/ } " != *" com.apple.security.app-sandbox=false "* ]]; then
    problem "the app's entitlements lack the App Sandbox key set to false, or could not be read"
  fi

  if [[ "$label" == app ]]; then binary="$path/Contents/MacOS/Clarify"; else binary="$path"; fi
  if archs="$(lipo -archs "$binary" 2>/dev/null)"; then
    [[ "$(words_in_order "$archs")" == "$(words_in_order "$want")" ]] || problem "$label holds $archs, not $want"
  else
    problem "$label's executable cannot be read by lipo"
  fi
done

shown="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist" 2>/dev/null || true)"
[[ "$shown" == "$version" ]] || problem "the app carries version ${shown:-none}, not $version"
id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true)"
[[ "$id" == com.lucasvu-labs.clarify ]] || problem "the app's bundle ID is ${id:-missing}"
minimum="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist" 2>/dev/null || true)"
[[ "$minimum" == 26.0 ]] || problem "LSMinimumSystemVersion is ${minimum:-missing}, not 26.0"

if ((problems)); then
  echo "check-dist-app: $problems problem(s) in $app" >&2
  exit 1
fi
echo "check-dist-app: $version: ad hoc with the Hardened Runtime and no team, allowed entitlements only, $want, helper and its plist, macOS 26.0"
