---
id: ADR-CLARIFY-2026-10-29-002
status: accepted
date: 2026-10-29
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyDomain/Policies/SafetyExclusionPolicy.swift", "ClarifyKit/Sources/ClarifyData/FileSystem/RemovalGuard.swift", "ClarifyKit/Sources/ClarifyData/**"]
supersedes: []
superseded-by:
refs: ["owner, 2026-10-29: the approved bug-fix plan, D12 option A", SPEC-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-29-001]
---

# The safety policy compares paths as the file system does, and every removal checks where a path's links lead

## Rule

`SafetyExclusionPolicy` compares paths as APFS does: whatever their case, and with `/var`, `/tmp` and `/etc` taken for the `/private` folders they link to. It reads no file. Before a removal or an eviction acts on a path, it asks the policy through `RemovalGuard`, which checks the path as written and its real path, and refuses the path if either form is protected. A scan's filter asks the policy directly and resolves no link.

## Context

The 2026-10-27 refactor pinned the policy's answers with their gaps (SY-12, DL-16):

- both checks compared the standardized path case-sensitively, so `/system/x` was not protected though APFS takes it for `/System/x`;
- `/var/db/x` was not protected though it is `/private/var/db/x`, `/tmp` was no root, and `/private/var`, `/private/etc` and `/private/tmp` were not refused as roots;
- the removal loops checked only the path as written, so a path through a link, such as `<folder>/sys/true` where `sys` links to `/usr/bin`, passed the last check before `trashItem`.

On 2026-10-29 the owner approved the bug-fix plan, which chose option A for D12: compare resolved and case-folded paths, and add the aliases.

## Decision

- The policy puts each path, and each of its lists, in one comparable form: standardized, lowercased, and through `/private` when it starts at `/var`, `/tmp` or `/etc`. `/tmp` joins the roots. The lists are put in that form once.
- `RemovalGuard` in ClarifyData checks the path as written and its real paths. One is what `realpath` gives for the longest part of the standardized path that exists, with `/private` kept and the rest appended; it moved there from `ThreatRemover`. The other, for a path that exists, is what `realpath` gives for the path exactly as given, which follows a link before a `..` after it, as moving that path would. Every removal loop, and Cloud Files's eviction, asks `RemovalGuard` instead of the policy.
- A path that is itself a link into a protected place is refused, though moving it would move only the link, as Security's Remove already does (ADR-CLARIFY-2026-10-29-001).

## Rejected alternatives

- Resolving links in the policy itself: Domain would read the file system, and every scan would pay for it on each item.
- Making only Storage Map's selection rule use the policy (option B): the gaps stay in every other removal.
- Keeping the pinned answers (option C): the last line of defense keeps its holes.

## Consequences

- More paths are refused, and none that was refused passes now.
- The scans list what they listed before, unless case or an alias now makes it protected; a path through a link is still listed, and its removal refuses it.
- The places the plan left out stay as they were: `/private/var/*`, the children of `/Library` and `/Users/Shared`.

## Confirmation

`SafetyExclusionPolicyTests` pin both checks' answers in the new form. `RemovalGuardTests` and each removal loop's test in `TrashMoverTests`, plus the Chrome cache test in `PersistenceScannerTests`, hand the loops a path through a link into `/usr/bin` and check that nothing is moved. The independent review checks the change.

## Revisit when

A removal needs to act on a link whose target is protected, or the owner wants more of `/private/var`, `/Library` or `/Users/Shared` protected.
