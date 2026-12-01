---
id: ADR-CLARIFY-2026-10-24-003
status: accepted
date: 2026-10-24
decision-makers: [owner]
scope: ["*"]
supersedes: []
superseded-by:
refs: ["owner request 2026-10-24: build full features for clarify", ADR-WS-2026-10-22-001]
---

# Modular Multi-Process Architecture for Clarify

## Rule

Organize Clarify into a modular, multi-process architecture consisting of a primary desktop application (`Clarify.app`), a menu bar companion (`ClarifyMenuBar.app`), and an isolated privileged launchd daemon (`ClarifyHelper`), coordinated through strongly typed XPC interfaces.

## Context

A comprehensive system utility must satisfy diverse execution models:
- Interactive, rich visual presentation (Checkup, Storage Map, Junk Files inspection).
- Persistent, low-overhead status monitoring in the macOS menu bar (CPU, RAM, thermals, battery).
- Secure, root-level operations that must not run within the user-facing GUI process.

## Decision

1. **Three Process Tiers**:
   - `Clarify`: GUI application (AppKit + SwiftUI).
   - `ClarifyMenuBar`: Status bar agent (`LSUIElement = true`) living in `Contents/Library/LoginItems`.
   - `ClarifyHelper`: Privileged launchd daemon living in `Contents/Library/LaunchDaemons` and registered via `SMAppService.daemon`.
2. **Local Package Separation**:
   - `ClarifyKit`: Contains `ClarifyCore`, `ClarifyStorage`, `ClarifyPlatform`, `ClarifyUI`, and `ClarifyHelperInterface`.
3. **Strict Privilege Separation**:
   - The GUI app performs read-only scanning and non-privileged deletions directly.
   - Privileged operations (system maintenance scripts, root cache pruning, Time Machine snapshot thinning) require explicit authorization and delegation to `ClarifyHelper` via signed XPC.

## Consequences

- Prevents GUI lag during background sensor updates.
- Adheres to macOS security best practices by minimizing root-level code execution.
