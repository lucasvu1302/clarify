---
id: ADR-CLARIFY-2026-10-26-006
status: accepted
date: 2026-10-26
decision-makers: [owner]
scope: ["Clarify/**", "ClarifyKit/**", "Makefile", "AGENTS.md", "CLAUDE.md", ".agents/**", "scripts/**"]
supersedes: []
superseded-by:
refs: ["owner message 2026-10-26: 'tiện xóa pseudocode giùm a vì dự án đã chuẩn chỉnh rồi'", "owner option-card answer 2026-10-26: 'Xóa hẳn docs/reference/ + scripts/parity/, gỡ cổng make parity và cập nhật ADR/AGENTS.md để sửa code trực tiếp trong ClarifyKit'", ADR-CLARIFY-2026-10-25-001, ADR-CLARIFY-2026-10-25-002, ADR-CLARIFY-2026-10-26-001]
---

# Retire the prototype reference and parity gate; develop directly in Clarify and ClarifyKit

## Rule

`Clarify/` and `ClarifyKit/` are the sole source of truth. `docs/reference/` and `scripts/parity/` are retired, `make parity` and `make prototype` are removed, and `make lint` and `make format` check all Swift sources across `Clarify/` and `ClarifyKit/`.

## Context

ADR-CLARIFY-2026-10-25-001 kept the single-target prototype in `docs/reference/` and enforced `make parity` (`scripts/parity/port-map.json` and `seams.json`) while the port into the Clean Architecture Xcode project and Swift package was verified. Now that the Clean Architecture project is complete and features such as 3D hero artwork rendering and real disk scanning in Storage Map are developed directly in `ClarifyKit`, maintaining a copy of the prototype and recording every edit as a diff seam in `scripts/parity/seams.json` only adds friction. On 2026-10-26 the owner asked to remove the prototype reference and parity gate so all future work happens directly in the Xcode project and `ClarifyKit`.

## Decision

- Remove `docs/reference/` and `scripts/parity/`, along with the `make prototype` and `make parity` targets in `Makefile`.
- Remove the `docs/reference/` write-protection rules from `.agents/hooks/guard.py` and `.agents/hooks/test_guard.py`; all other safety, credential, system, maintenance and Git rules in the guard remain unchanged.
- Run `swift-format lint --strict` and `swift-format format` across all Swift files in `Clarify/` and `ClarifyKit/`.
- Keep `make snapshots` and `make snapshots-vi` via `scripts/snapshots.sh`, rendering `ClarifySnapshots` into `build/snapshots/en` and `build/snapshots/vi`.
- Replace the hardcoded sample numbers in `StorageMapScanner` with 100% real APFS volume and directory scanning, plus on-demand `loadChildren(for:)` drill-down into any nested directory in `StorageMapScreen`.

## Consequences

- Changes to `Clarify/` and `ClarifyKit/` no longer require entries in `scripts/parity/seams.json` or `port-map.json`.
- Clean Architecture layer boundaries (`ClarifyDomain`, `ClarifyData`, `ClarifyPresentation`, `ClarifyComposition`), Swift 6 strict concurrency, String Catalog checks (`make strings-check`), unit tests (`make test`), strict formatting (`make lint`) and AI config checks (`make ai-config-check`) govern all changes through `make check`.
