#!/usr/bin/env bash
# Re-signs the copy of Clarify.app that make dmg packs, ad hoc, so the disk image carries none of the owner's signing
# identity: no certificate, no team, no team-prefixed entitlement. The helper is signed first, then the app around it,
# both with the Hardened Runtime and the entitlements they had, minus the keys that name the team and
# get-task-allow. Then it checks both signatures with filtered lines and stops (exit 1) when either still has a team,
# so make dmg never packs an app that does. An ad hoc app has no team, so ClarifyHelper fails closed and Clarify asks
# for the administrator's password instead (ADR-CLARIFY-2026-11-30-001).
#
# Usage: scripts/dmg_adhoc_sign.sh <staged Clarify.app> <helper executable name>
set -euo pipefail

app="${1:?usage: dmg_adhoc_sign.sh <app> <helper name>}"
helper="$app/Contents/MacOS/${2:?usage: dmg_adhoc_sign.sh <app> <helper name>}"
# Outside the staging folder, which hdiutil packs whole.
work="$(dirname "$(dirname "$app")")"
entitlements="$work/dmg-entitlements.plist"

for target in "$helper" "$app"; do
    codesign --display --entitlements - --xml "$target" > "$entitlements" 2>/dev/null || : > "$entitlements"
    if [ -s "$entitlements" ]; then
        for key in com.apple.application-identifier com.apple.developer.team-identifier keychain-access-groups \
            com.apple.security.get-task-allow; do
            /usr/libexec/PlistBuddy -c "Delete :$key" "$entitlements" >/dev/null 2>&1 || true
        done
        codesign --force --sign - --options runtime --entitlements "$entitlements" "$target"
    else
        codesign --force --sign - --options runtime "$target"
    fi
done
: > "$entitlements"

for target in "$helper" "$app"; do
    info="$(codesign --display --verbose=2 "$target" 2>&1)"
    grep -q '^Signature=adhoc' <<<"$info" || { echo "dmg: not signed ad hoc: $target" >&2; exit 1; }
    grep -q '^TeamIdentifier=not set' <<<"$info" || { echo "dmg: still signed with a team: $target" >&2; exit 1; }
    echo "dmg $(basename "$target"): Signature=adhoc, TeamIdentifier not set"
done
codesign --verify --deep --strict "$app"
