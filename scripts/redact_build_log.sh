#!/usr/bin/env bash
# Filters xcodebuild output (stdin to stdout) so no terminal, log or agent transcript keeps the owner's signing
# identity: drops the "Signing Identity:" lines, and masks certificate hashes, the application and team identifiers in
# the entitlements xcodebuild prints, quoted or not, certificate names, and the team ID that Config/Local.xcconfig
# names. scripts/run_redacted.sh runs every xcodebuild of the Makefile and of scripts/snapshots.sh through it and returns
# xcodebuild's own status: the make macOS ships (GNU Make 3.81) ignores .SHELLFLAGS, so a recipe never pipes into it.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The value as written, without a trailing // comment or quotes.
team="$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*//p' "$root/Config/Local.xcconfig" 2>/dev/null |
    head -n 1 | sed -e 's://.*$::' -e 's/["'"'"']//g' | tr -d '[:space:]')"

args=(
    -E
    -e '/Signing Identity:/d'
    -e 's/(--sign[ =])[0-9A-Fa-f]{40}/\1<redacted>/g'
    -e 's/("com\.apple\.(application-identifier|developer\.team-identifier)" = "?)[^";]*/\1<redacted>/g'
    -e 's/((Apple Development|Apple Distribution|Developer ID Application|Mac Developer): )[^"]*/\1<redacted>/g'
)
if [[ "$team" =~ ^[A-Z0-9]{10}$ ]]; then
    args+=(-e "s/${team}/<team>/g")
fi

# -l: line-buffered, so make watch and long builds still stream.
exec sed -l "${args[@]}"
