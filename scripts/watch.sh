#!/usr/bin/env bash
# Rebuilds the Debug app each time a file it is built from changes, and opens it again: test while you edit, with no
# ⌘R. The errors and faults macOS and SwiftUI report for the app show here, and so does the path of a crash report
# when it crashes. Use it instead of ⌘R in Xcode, not beside it, or two Debug apps put two items in the menu bar.
# Ctrl-C stops the app and the watch.
#   make watch
# Environment:
#   WATCH_APP=<executable>   what runs after each build (`make watch` passes the Makefile's DEBUG_APP; this default
#                            is for running the script directly)
set -euo pipefail
# The real path, without symbolic links, so the app's path below is the one `ps` shows for it.
cd -P "$(dirname "$0")/.."

APP="${WATCH_APP:-build/DerivedData/Build/Products/Debug/Clarify.app/Contents/MacOS/Clarify}"
case "$APP" in
  /*) APP_PATH="$APP" ;;
  *) APP_PATH="$PWD/$APP" ;;
esac
# The bundle LaunchServices opens.
BUNDLE="${APP_PATH%/Contents/MacOS/*}"
# What the Debug app is built from: the app target, the package's sources and manifest, the project and its shared
# scheme, and the signing settings in Config, not Xcode's per-user state, which changes as Xcode is used.
# ClarifySnapshots is a tool outside the app.
WATCHED=(Clarify ClarifyHelper ClarifyKit/Sources ClarifyKit/Package.swift Clarify.xcodeproj/project.pbxproj
  Clarify.xcodeproj/xcshareddata Config)
REPORTS="$HOME/Library/Logs/DiagnosticReports"
# Touched right before the app opens, so a crash report written after it stands apart from older ones.
MARKER="build/watch/opened"
app_pid=""
log_pid=""
# While the app opens: the copies of this build that already ran before (`make run`, say), and whether it is opening.
before=""
opening=""

# Every watched file with its modification time to the nanosecond: a save, a new file or a removed one changes it. A
# file that vanishes while it is read (an editor's temporary file) changes it too, which costs one extra build at most.
fingerprint() {
  find "${WATCHED[@]}" -path ClarifyKit/Sources/ClarifySnapshots -prune -o -type f ! -name '.*' -print0 |
    xargs -0 stat -f '%Fm %N' 2>/dev/null | shasum
}

# Whether a pid is a job this script started and that still runs (the log stream).
running_job() { [[ -n "$1" ]] && jobs -pr | grep -qx "$1"; }

# Whether the app this script opened still runs: its pid, still running this build's executable. Checked right before
# each signal, so a signal never reaches a process that took the pid over. `-ww`: `ps` would otherwise cut the path to
# the terminal's width.
own_app() { [[ -n "$app_pid" ]] && [[ "$(ps -ww -p "$app_pid" -o comm= 2>/dev/null)" == "$APP_PATH" ]]; }

stop_log() {
  if running_job "$log_pid"; then kill "$log_pid" 2>/dev/null || true; fi
  [[ -z "$log_pid" ]] || wait "$log_pid" 2>/dev/null || true
  log_pid=""
}

# The app gets SIGTERM, like an app quit from Activity Monitor, and the watch waits for it to go. False when it still
# runs after 10 s: it then stays the copy this script follows, and no second one opens beside it.
stop_app() {
  if own_app; then
    kill "$app_pid" 2>/dev/null || true
    for _ in {1..100}; do
      own_app || break
      sleep 0.1
    done
    if own_app; then
      echo "▸ The app (pid $app_pid) is still running after 10 s." >&2
      return 1
    fi
  fi
  stop_log
  app_pid=""
}

# The newest crash report macOS wrote for the app since it opened, if any: only its name is read. `Clarify-` leaves out
# the reports of other tools whose names start with Clarify, such as ClarifySnapshots.
crash_report() {
  [[ -f "$MARKER" && -d "$REPORTS" ]] || return 0
  find "$REPORTS" -maxdepth 1 -name 'Clarify-*.ips' -newer "$MARKER" -print 2>/dev/null | sort | tail -n 1 || true
}

# The copy of this build's executable that the last open started: one that was not running before it, if any.
new_copy() {
  local pid
  for pid in $(pgrep -f -x "$APP_PATH" || true); do
    [[ " $before " == *" $pid "* ]] || echo "$pid"
  done | tail -n 1
}

# Opened through LaunchServices, not as a child of this shell: macOS then holds the app responsible for itself and
# checks its permissions (Full Disk Access, Accessibility, Automation) against its own signature. As a child of the
# shell, they would be checked against the app the terminal runs in. Ad hoc builds change their signature, so macOS may
# ask again after a build. `-g` keeps the app behind the terminal; `-n` opens a new copy.
start_app() {
  if ! stop_app; then
    echo "▸ Not opening a second copy while it runs. Quit it, then save a file." >&2
    return
  fi
  mkdir -p "$(dirname "$MARKER")"
  touch "$MARKER"
  before="$(pgrep -f -x "$APP_PATH" | tr '\n' ' ' || true)"
  opening=1
  if ! open -g -n "$BUNDLE"; then
    opening=""
    echo "▸ macOS could not open the app. Save a file to try again." >&2
    return
  fi
  for _ in {1..100}; do
    app_pid="$(new_copy)"
    [[ -z "$app_pid" ]] || break
    sleep 0.1
  done
  opening=""
  if ! own_app; then
    app_pid=""
    echo "▸ The app did not start. Save a file to try again." >&2
    return
  fi
  # macOS fails to register a build folder's app with App Intents and logs the same errors at every start: left out.
  /usr/bin/log stream --style compact --process "$app_pid" \
    --predicate '(messageType == error OR messageType == fault) AND NOT (subsystem == "com.apple.appintents") AND NOT (eventMessage CONTAINS "intents framework")' &
  log_pid=$!
  echo "▸ Running (pid $app_pid). Save a file to rebuild it; Ctrl-C stops."
}

# On the way out, a copy that was still opening when the signal came is looked for during 2 s, so it stops too.
cleanup() {
  if [[ -z "$app_pid" && -n "$opening" ]]; then
    for _ in {1..20}; do
      app_pid="$(new_copy)"
      [[ -z "$app_pid" ]] || break
      sleep 0.1
    done
  fi
  stop_app || stop_log
}

# A second Ctrl-C during the cleanup is ignored, so the app is always stopped. The app is not in the terminal's process
# group, so closing the terminal (SIGHUP) stops it here too.
trap 'trap "" INT TERM HUP; cleanup' EXIT
trap 'exit 130' INT TERM
trap 'exit 129' HUP

others="$(pgrep -f '/Clarify.app/Contents/MacOS/Clarify' | tr '\n' ' ' || true)"
if [[ -n "$others" ]]; then
  echo "▸ Another Clarify is running (pid ${others% }, from Xcode or make run?): quit it so that one menu bar item shows." >&2
fi

last=""
while true; do
  current="$(fingerprint || true)"
  if [[ "$current" == "$last" ]]; then
    # The app quit on its own (its menu's Quit, or a crash): say so once, with the crash report when macOS writes one.
    if [[ -n "$app_pid" ]] && ! own_app; then
      app_pid=""
      stop_log
      report=""
      for _ in {1..30}; do
        report="$(crash_report)"
        [[ -z "$report" ]] || break
        sleep 0.2
      done
      if [[ -n "$report" ]]; then
        echo "▸ The app crashed: $report" >&2
        echo "▸ Fix it and save a file to build and run it again." >&2
      else
        echo "▸ The app quit. Save a file to build and run it again."
      fi
    fi
    sleep 1
    continue
  fi
  # A Save All writes several files: let it finish, then build what is on disk.
  sleep 0.3
  last="$(fingerprint || true)"
  echo "▸ Building the Debug app…"
  started=$SECONDS
  if make -s build BUILD_FLAGS=-quiet; then
    echo "▸ Built in $((SECONDS - started)) s."
    start_app
  elif [[ -n "$app_pid" ]]; then
    echo "▸ The build failed; the app keeps running the last build. Fix it and save again." >&2
  else
    echo "▸ The build failed. Fix it and save again." >&2
  fi
done
