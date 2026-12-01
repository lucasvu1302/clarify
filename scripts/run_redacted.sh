#!/usr/bin/env bash
# Runs a command, xcodebuild in the Makefile, with its output filtered through scripts/redact_build_log.sh, and exits
# with the command's own status. The status comes from PIPESTATUS here rather than from make, because the make macOS
# ships (GNU Make 3.81) ignores .SHELLFLAGS, so a recipe's `xcodebuild ... | filter` would end with the filter's 0 and
# hide a failed build or test run.
#
# Usage: scripts/run_redacted.sh <command> [arguments...]
set -u

"$@" 2>&1 | "$(dirname "${BASH_SOURCE[0]}")/redact_build_log.sh"
statuses=("${PIPESTATUS[@]}")
if [ "${statuses[0]}" -ne 0 ]; then
    exit "${statuses[0]}"
fi
exit "${statuses[1]}"
