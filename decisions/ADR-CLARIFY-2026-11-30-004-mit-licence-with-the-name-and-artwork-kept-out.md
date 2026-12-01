---
id: ADR-CLARIFY-2026-11-30-004
status: accepted
date: 2026-11-30
decision-makers: [owner]
scope: ["LICENSE", "README.md", "CONTRIBUTING.md", "Clarify/Assets.xcassets/AppIcon.appiconset/**", "docs/images/**"]
supersedes: []
superseded-by:
refs: ["owner 2026-11-30: 'sau khi refactor xong a cần e update repo để chuẩn hóa vì a chuẩn bị open source dự án này nhé'", "owner option card 2026-11-30: 'MIT cho cả app và web (Recommended)'", "owner option card 2026-11-30: 'Đổi tên ở task riêng (Recommended)'", SPEC-CLARIFY-2026-11-30-007, ADR-CLARIFY-2026-10-24-002, ADR-CLARIFY-2026-10-25-001]
---

# Clarify's code is under the MIT License, and its name and artwork stay out of it

## Rule

Keep LICENSE GitHub's MIT text, changed only in its year and holder (2026, Lucasvu Labs), for Clarify's code and documentation. The Clarify name, the app icon and the pictures in docs/images stay out of it, all rights reserved, and so do the other apps' icons those pictures show, which belong to their owners; CODE_OF_CONDUCT.md keeps the Contributor Covenant's own licence. README › License says so.

## Context

The repository had no licence file, so its code was all rights reserved and GitHub would show no licence: once public, nobody could legally reuse, change or redistribute it, and contributions would come without terms. On 2026-11-30 the owner said Clarify will be open source and asked for the repository to follow nookbar, which chose the MIT License with its name and artwork kept out on the same day. In an option card the owner chose the MIT License for both the app and its site, `web/`, which carries the same licence in its own repository.

ADR-CLARIFY-2026-10-24-002 bars third-party code and assets, and Clarify has none, so no other licence binds its code and any licence would fit. Two things in the repository are not Clarify's own all the same: `CODE_OF_CONDUCT.md` is the Contributor Covenant 2.0, under CC BY 4.0 with its attribution, and the README's pictures show other apps' icons as Clarify lists those apps. The choice does not lift that rule. ADR-CLARIFY-2026-10-25-001 still asks for Clarify's names to be its own before any public build; the owner chose to rename the modules in a task of their own before the repository goes public.

## Decision

- `LICENSE` is GitHub's MIT template (`gh api licenses/mit --jq .body`) with the year 2026 and the holder Lucasvu Labs, the name the bundle ID (`com.lucasvu-labs.clarify`) and nookbar's licence carry. Nothing else in it changes, so GitHub recognises it as MIT.
- The licence covers the code, tests, scripts, documentation, specs and decisions in the repository, except `CODE_OF_CONDUCT.md`, which keeps the Contributor Covenant's licence, and what the next point names.
- It does not cover the Clarify name or its artwork: the app icon in `Clarify/Assets.xcassets/AppIcon.appiconset/` and the pictures in `docs/images/` stay all rights reserved, and the other apps' icons and names those pictures show belong to their owners. README › License says so beside the link to `LICENSE`, and asks a fork or a copy that is distributed to use a name and an icon of its own.
- The README shows a licence badge that links to `LICENSE`, CONTRIBUTING.md says contributions come in under it, and CHANGELOG's `[Unreleased]` names it.
- The app's interface is not part of this record: it shows no copyright line, and adding one is a change to interface text and its Vietnamese translation of its own.

## Rejected alternatives

- MIT for the app only, with the site left without a licence as nookbar's site is: contributions to the site would come without terms (option card).
- Apache-2.0: an explicit patent grant and a clause that grants no right to the name, at the cost of a much longer text and a licence nookbar does not use (option card).
- Writing the exception for the name and artwork into `LICENSE`: GitHub would no longer recognise the file as MIT.
- The owner's own name as the holder: personal data in every copy, while the bundle ID and the app already name Lucasvu Labs.
- No licence: a public repository whose code nobody may reuse, with contributions that come without terms.

## Consequences

- Anyone may use, change and redistribute Clarify's code, closed-source too, as long as the copyright and permission notice stays with it. A copy that is distributed needs a name and an icon of its own.
- Under GitHub's Terms of Service, a contribution to a repository with a licence notice comes in under that licence.
- Relicensing later needs the consent of everyone whose contribution has landed by then.

## Confirmation

Review: `LICENSE` differs from `gh api licenses/mit --jq .body` only in its copyright line. Once the repository is public, its About sidebar shows the MIT License. README › License names what the licence leaves out, and `make release-scripts-check` checks that it does.

## Revisit when

The owner wants a patent grant, copyleft or a trademark policy, or a file under another licence would join the repository.
