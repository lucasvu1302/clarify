# Clarify: root-cause-debugging

- Evidence Clarify leaves: the build log (`make build 2>&1`, or `GetBuildLog` from Xcode's MCP tools); crash reports `~/Library/Logs/DiagnosticReports/Clarify-*.ips` (a Swift 6 run-time isolation failure names the actor and the call); the unified log (`log show --last 10m --predicate 'process == "Clarify"'`); the comparison `make snapshots` writes; `git log -p` and `git diff` on the failing code.
- Find the first boundary where the data goes wrong: the adapter's read, the port, the use case, the screen's state, the view.
- Never investigate by pressing the app's actions, running the maintenance commands, probing permissions, scanning the owner's real folders or adding code that logs file contents or personal data. UI steps are the owner's: ask for the exact steps and what they saw. A read a guard denies becomes a command for the owner in a fenced `bash` block.
- Regression tests use the `ClarifyTestSupport` fakes and temporary folders, and fail on the old code because of the bug. Report in Vietnamese.
