---
id: ADR-CLARIFY-2026-10-24-002
status: accepted
date: 2026-10-24
decision-makers: [owner]
scope: ["*"]
supersedes: []
superseded-by:
refs: ["owner directive 2026-10-24: Original implementation policy for Clarify", ADR-WS-2026-10-22-001]
---

# Original Intellectual Property & Architecture Policy

## Rule

Develop Clarify strictly as an independent, original software product. The repository must contain zero copied proprietary code, zero third-party assets, and zero trademarked or copyrighted naming from external commercial software.

## Context

Our application must be 100% original work owned legally and intellectually.

## Decision

1. **Independent Functional Specification**: All domain requirements, rules, and algorithms are documented as platform behaviors and official Apple API contracts in `docs/specs/clarify-v1.md`.
2. **Fresh Native Implementation**: All Swift 6 models, engines, views, and helpers are synthesized from first principles using Apple's official frameworks (`Foundation`, `AppKit`, `SwiftUI`, `UniformTypeIdentifiers`, `ServiceManagement`, `IOKit`, `CoreServices`).
3. **No External Asset Ingestion**: All icons, vector graphics, shaders, and visual design elements are crafted originally using Apple SF Symbols and standalone vector paths.

## Consequences

- 100% intellectual property ownership with zero legal risk.
- Maintainable, modern Swift 6 codebase free of legacy Objective-C design baggage.
