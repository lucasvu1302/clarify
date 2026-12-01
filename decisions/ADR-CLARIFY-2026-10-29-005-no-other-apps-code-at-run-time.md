---
id: ADR-CLARIFY-2026-10-29-005
status: accepted
date: 2026-10-29
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/**", "ClarifyKit/Sources/ClarifyComposition/**", "ClarifyKit/Tests/**"]
supersedes: []
superseded-by:
refs: ["owner, 2026-10-29: option card for D2, remove all three", ADR-CLARIFY-2026-10-24-002]
---

# Clarify runs no other app's code and takes no results from another app's private data

## Rule

Clarify keeps clear of other apps' code and results:

- It loads no framework, library or binary of another app.
- It swaps no method of another app's classes.
- It uses no other app's keychain access group.
- It takes no result from another app's private data, such as another cleaner's update cache.

It uses Apple's public frameworks (ADR-CLARIFY-2026-10-24-002). Scanning other apps' files to measure, list or remove them for the user stays as before. This covers caches, logs, leftovers and browser traces.

## Context

The 2026-10-27 refactor found three paths that ran a commercial cleaner's code or used its data (D2: JC-1, PP-1, PP-7):

- **Look-alike Photos.** The photo hashing loaded 11 frameworks from that cleaner's app bundle in `/Applications` and called its image hash function when the app was installed. Otherwise it used Clarify's own 256-bit dHash.
- **Security.** It loaded 19 of that cleaner's binaries and swapped a method of one of its classes. It then configured that engine with its maker's keychain access group, and named it "Clarify Guard Engine" on the completion screen.
- **Apps.** It read that cleaner's private update cache before its own update sources.

ADR-CLARIFY-2026-10-24-002 asks for an independent app built on Apple's frameworks. Results could also differ between builds, as Debug builds turn the Hardened Runtime off and Release builds keep it. On 2026-10-29 the owner chose to remove all three.

## Decision

- **Look-alike Photos:** hashes photos with Clarify's dHash alone.
- **Security's deep scan:** always walks with `DeepFileAuditor`, and the completion screen names no engine.
- **Apps:** looks for updates through the App Store receipt lookup and the app's own Sparkle feed.

## Rejected alternatives

- Keeping the three paths behind seams, so tests never load them: the shipped app would still run another app's code.
- Keeping them as they were.

## Consequences

- Look-alike Photos groups can change, as Clarify's dHash decides them alone.
- Security can find fewer threats.
- Fewer apps can show an update.
- Tests and Clarify never load another app's code.
- Hashing photos in parallel (refactor batch 34) becomes possible.
