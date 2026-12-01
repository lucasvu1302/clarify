# Clarify: planning-workflow

- Evidence names the owning module and port (`docs/architecture.md`), the records in `DECISIONS.md` that apply, the spec section (`docs/specs/clarify-v1.md`) and the signal that shows the change works.
- Safety check before the plan: does the change delete or move the owner's files, run a privileged or maintenance command, probe or change a permission, or touch a V3 area (`AGENTS.md` "Verification")? The plan names each one, and the owner decides it.
- Reuse decision: the closest existing port, adapter, use case or view, with its path. New platform code names its port, its adapter, its wiring in `ClarifyRuntime` and its fake in `ClarifyTestSupport`.
- Deliverable checks: `swift test --package-path ClarifyKit --filter <Suite>`, `make check`, `make build`, `make snapshots` when the interface changes, `make release` for V3.
- Each plan lists the updates to `README.md`, `docs/behavior.md`, `docs/development.md`, `docs/architecture.md`, `CHANGELOG.md` and new records in `decisions/` (Clarify's own format, `DECISIONS.md` by hand).
- Approval covers the plan's scope only: never a dependency, replaced type, commit, tag, release or pressing an action that touches the Mac.
