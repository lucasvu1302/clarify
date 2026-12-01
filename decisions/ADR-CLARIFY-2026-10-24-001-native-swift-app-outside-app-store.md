---
id: ADR-CLARIFY-2026-10-24-001
status: accepted
date: 2026-10-24
decision-makers: [owner]
scope: ["*"]
supersedes: []
superseded-by:
refs: ["owner choice 2026-10-24: build native macOS full-featured cleaning and maintenance utility", ADR-WS-2026-10-22-001, ADR-WS-2026-10-22-002]
---

# Clarify is a native Swift 6 app shipped outside the Mac App Store

## Rule

Build Clarify in Swift 6 using AppKit and SwiftUI. Target macOS 14 (Sonoma) and later. Sign with Developer ID, notarize with Apple, and distribute outside the Mac App Store without the App Sandbox.

## Context

Clarify requires unrestricted access to scan system-level caches, developer frameworks (`DerivedData`), user library containers (`~/Library/Containers`, `~/Library/Caches`), global launch daemons (`/Library/LaunchDaemons`, `/Library/LaunchAgents`), and execute privileged maintenance commands (RAM purge, DNS cache flush, Spotlight re-index).

The App Sandbox strictly forbids:
1. Deep recursive inspection and deletion of other applications' sandboxed containers.
2. Managing launchd services and system daemons.
3. Accessing system-wide hardware sensors and disk volume structures.

## Decision

1. **Native Swift 6**: High-performance asynchronous filesystem traversal using modern concurrency (`actor`, `Sendable`, `TaskGroup`).
2. **Outside Mac App Store**: Shipped as a signed and notarized `.dmg` / `.app` bundle with Developer ID and Hardened Runtime.
3. **Privileged Helper**: Registered through `ServiceManagement` (`SMAppService.daemon`) to execute root-level maintenance operations safely.

## Rejected alternatives

- Mac App Store Sandbox: blocks deep cleaning, cache pruning, launch daemon management, and system sensors.
- Electron / Web technologies: massive memory overhead, lacks direct Swift 6 concurrency, IOKit access, and FSEvents streaming.

## Consequences

- Full capabilities to clean junk files, optimize performance, and inspect storage.
- Requires Developer ID certificate and Apple notary service for distribution.
